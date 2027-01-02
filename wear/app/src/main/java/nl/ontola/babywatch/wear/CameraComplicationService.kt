package nl.ontola.babywatch.wear

import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.Icon
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.PhotoImageComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

/**
 * Achtergrond van watchface C: een recente snapshot van de babycamera
 * (rechtstreeks van de Reolink, of via Home Assistant), ingezoomd op de uitsnede die op de telefoon is ingesteld.
 * Ververst elke 5 minuten (het minimum voor complicaties), en vaker als de
 * telefoon bij beweging of huilen beelden pusht. Een tik opent live beeld.
 * Meldt de huildetectie van de Reolink dat de baby huilt, dan krijgt het
 * beeld een rode rand.
 */
class CameraComplicationService : SuspendingComplicationDataSourceService() {

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? {
        if (request.complicationType != ComplicationType.PHOTO_IMAGE) return null
        // Nooit een lege (zwarte) achtergrond: lukt een vers beeld niet, dan
        // het laatste beeld dat er is met de reden erop, of alleen de reden.
        val bitmap = withContext(Dispatchers.IO) { background(this@CameraComplicationService) }
        return PhotoImageComplicationData.Builder(
            Icon.createWithBitmap(bitmap),
            PlainComplicationText.Builder("Babycamera").build(),
        ).setTapAction(
            // Tik op de achtergrond: live beeld en geluid.
            android.app.PendingIntent.getActivity(
                this,
                0,
                android.content.Intent(this, LiveActivity::class.java)
                    .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                android.app.PendingIntent.FLAG_IMMUTABLE,
            ),
        ).build()
    }

    override fun getPreviewData(type: ComplicationType): ComplicationData? = null

    companion object {
        /** Watchface is 450 bij 450; 320 houdt de bitmap onder de binder-limiet. */
        const val SIZE = 320
        private const val TAG = "BabywatchCamera"

        /** Beelden die de telefoon pusht gelden zo lang als vers. */
        private const val PUSHED_FRESH_MS = 60_000L

        /** Net opgehaald door de tegel of de app: niet meteen nog eens. */
        private const val OWN_FRESH_MS = 15_000L

        private fun pushedFile(context: Context) = java.io.File(context.filesDir, "frame.jpg")

        /** Een beeld dat de telefoon bij beweging of huilen stuurde (via Bluetooth). */
        fun savePushed(context: Context, jpeg: ByteArray, at: Long) {
            val tmp = java.io.File(context.filesDir, "frame.tmp")
            tmp.writeBytes(jpeg)
            tmp.renameTo(pushedFile(context))
            pushedFile(context).setLastModified(if (at > 0) at else System.currentTimeMillis())
        }

        private fun lastFile(context: Context) = java.io.File(context.filesDir, "last.jpg")

        /**
         * Het nieuwste beeld dat al op het horloge staat (gepusht door de
         * telefoon of zelf opgehaald), zonder netwerk. Voor de tegel.
         */
        fun newestSaved(context: Context): java.io.File? =
            listOf(pushedFile(context), lastFile(context)).filter { it.exists() }.maxByOrNull { it.lastModified() }

        /**
         * Altijd iets om te tonen: een vers beeld, anders het laatste beeld
         * dat er ooit was met de reden erop, anders alleen de reden. De
         * wijzerplaat houdt dit beeld minutenlang vast, dus er staat altijd bij
         * hoe laat het gemaakt is.
         */
        fun background(context: Context): Bitmap {
            val store = ConfigStore.of(context)
            if (!store.hasCamera) {
                return stamped(context, "Geen camera ingesteld") ?: message("Geen camera ingesteld", "Kies een camera in de app op je telefoon")
            }
            // Scherm uit (ambient): geen wifi en netwerk wakker maken voor een
            // beeld dat niemand ziet. Het laatste beeld blijft staan; een
            // beeld dat de telefoon bij beweging of huilen pusht komt wel door.
            val screenOn = context.getSystemService(android.os.PowerManager::class.java)?.isInteractive ?: true
            if (!screenOn) stamped(context, null)?.let { return it }
            fun fresh(f: java.io.File, ms: Long) = f.exists() && System.currentTimeMillis() - f.lastModified() < ms
            val recent = fresh(pushedFile(context), PUSHED_FRESH_MS) || fresh(lastFile(context), OWN_FRESH_MS)
            val why = if (recent || snapshot(context) != null) null else lastError ?: "Camera niet bereikbaar"
            return stamped(context, why) ?: message(why ?: "Camera niet bereikbaar", "Zit het horloge op de wifi thuis?")
        }

        /** Waarom het laatste beeld niet lukte; null als het lukte. */
        @Volatile var lastError: String? = null
            private set

        /** Vierkante, ingezoomde snapshot (met rode rand als de baby huilt), of null. */
        fun snapshot(context: Context): Bitmap? {
            val store = ConfigStore.of(context)
            if (!store.hasCamera) return null
            return runCatching { fetch(store) }
                .onFailure {
                    lastError = "Camera niet bereikbaar"
                    android.util.Log.w(TAG, "snapshot mislukt", it)
                }
                .getOrNull()
                ?.also { bmp ->
                    lastError = null
                    // Bewaren voor als de camera later even niet bereikbaar is.
                    runCatching {
                        val tmp = java.io.File(context.filesDir, "last.tmp")
                        tmp.outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 80, it) }
                        tmp.renameTo(lastFile(context))
                    }
                }
        }

        private fun fetch(store: ConfigStore): Bitmap? {
            val conn = (URL(store.snapUrl!!).openConnection() as HttpURLConnection).apply {
                connectTimeout = 5_000
                readTimeout = 8_000
                store.snapAuth?.let { setRequestProperty("Authorization", it) }
                PinnedTls.apply(this, store.snapPin)
            }
            try {
                if (conn.responseCode != 200) {
                    lastError = "Camera gaf fout ${conn.responseCode}"
                    android.util.Log.w(TAG, "snapshot: HTTP ${conn.responseCode}")
                    return null
                }
                // Klein decoderen: een 4-8 MP-snapshot volledig uitpakken kost
                // het horloge veel tijd en geheugen voor een beeld van 320 px.
                val bytes = conn.inputStream.use { it.readBytes() }
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                val (_, _, cw, ch) = store.crop.toList()
                val cropSide = maxOf(cw * bounds.outWidth, ch * bounds.outHeight)
                var sample = 1
                while (cropSide / (sample * 2) >= SIZE) sample *= 2
                val full = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
                    ?: return null
                val square = cropSquare(full, store.crop, SIZE)
                return if (isCrying(store)) withCryRing(square) else square
            } finally {
                conn.disconnect()
            }
        }

        /** Het nieuwste bewaarde beeld met de tijd erop; grijs als het oud is of verversen niet lukte. */
        private fun stamped(context: Context, why: String?): Bitmap? {
            val f = newestSaved(context) ?: return null
            val src = BitmapFactory.decodeFile(f.path) ?: return null
            return stamp(src, f.lastModified(), why)
        }

        /** Een vaste tijd en geen leeftijd: die zou op de wijzerplaat niet doortellen. */
        fun stamp(src: Bitmap, at: Long, why: String?): Bitmap {
            val out = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
            val c = Canvas(out)
            val old = why != null || Freshness.isOld(at)
            c.drawBitmap(
                src, null, android.graphics.Rect(0, 0, SIZE, SIZE),
                Paint(Paint.FILTER_BITMAP_FLAG).apply { if (old) colorFilter = Freshness.gray },
            )
            val today = android.text.format.DateUtils.isToday(at)
            val time = java.text.SimpleDateFormat(if (today) "HH:mm" else "d MMM HH:mm", java.util.Locale("nl")).format(java.util.Date(at))
            // Onder de knoppen van de wijzerplaat; de reden tussen datum en knoppen.
            val small = text(SIZE * 0.043f, bold = false)
            c.drawText("Beeld van $time", SIZE / 2f, SIZE * 0.92f, small)
            if (why != null) c.drawText(why, SIZE / 2f, SIZE * 0.54f, text(SIZE * 0.05f, bold = true))
            return out
        }

        private fun text(size: Float, bold: Boolean) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = size
            textAlign = Paint.Align.CENTER
            isFakeBoldText = bold
            setShadowLayer(4f, 0f, 1f, Color.BLACK)
        }

        /** Alleen tekst op een donkere achtergrond. */
        private fun message(title: String, detail: String): Bitmap {
            val out = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
            val c = Canvas(out)
            c.drawColor(Color.parseColor("#FF1E2430"))
            caption(c, title, detail, SIZE * 0.5f)
            return out
        }

        private fun caption(c: Canvas, title: String, detail: String, y: Float) {
            val big = text(SIZE * 0.06f, bold = true)
            val small = text(SIZE * 0.045f, bold = false).apply { color = Color.parseColor("#FFDDDDDD") }
            c.drawText(title, SIZE / 2f, y, big)
            c.drawText(detail, SIZE / 2f, y + SIZE * 0.065f, small)
        }

        private fun isCrying(store: ConfigStore): Boolean {
            val entity = store.cryEntity ?: return false
            if (!store.hasHa) return false
            val conn = (URL("${store.haUrl!!.trimEnd('/')}/api/states/$entity").openConnection() as HttpURLConnection).apply {
                connectTimeout = 3_000
                readTimeout = 3_000
                setRequestProperty("Authorization", "Bearer ${store.haToken}")
            }
            return try {
                conn.responseCode == 200 &&
                    conn.inputStream.bufferedReader().use { it.readText() }.contains(Regex("\"state\"\\s*:\\s*\"on\""))
            } catch (_: Exception) {
                false
            } finally {
                conn.disconnect()
            }
        }

        private fun withCryRing(src: Bitmap): Bitmap {
            val out = src.copy(Bitmap.Config.ARGB_8888, true)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 18f
                color = Color.parseColor("#FFFF5A5A")
            }
            Canvas(out).drawCircle(SIZE / 2f, SIZE / 2f, SIZE / 2f - 9f, paint)
            return out
        }


        /** Nieuw beeld of nieuwe stand: wijzerplaat en tegel opnieuw laten tekenen. */
        fun requestUpdate(context: Context) {
            ComplicationDataSourceUpdateRequester
                .create(context, ComponentName(context, CameraComplicationService::class.java))
                .requestUpdateAll()
            BabyTileService.requestUpdate(context)
        }

        /**
         * Snijdt de uitsnede uit en maakt hem vierkant rond hetzelfde midden,
         * zodat het ronde scherm gevuld is zonder vervorming.
         */
        fun cropSquare(src: Bitmap, crop: FloatArray, size: Int): Bitmap {
            val (fx, fy, fw, fh) = crop.toList()
            val cx = (fx + fw / 2) * src.width
            val cy = (fy + fh / 2) * src.height
            val side = maxOf(fw * src.width, fh * src.height)
                .coerceAtMost(minOf(src.width, src.height).toFloat())
            val left = (cx - side / 2).coerceIn(0f, src.width - side).toInt()
            val top = (cy - side / 2).coerceIn(0f, src.height - side).toInt()
            val square = Bitmap.createBitmap(src, left, top, side.toInt(), side.toInt())
            return Bitmap.createScaledBitmap(square, size, size, true)
        }
    }
}
