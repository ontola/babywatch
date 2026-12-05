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
 * Achtergrond van watchface C: een recente snapshot van de babycamera via
 * Home Assistant, ingezoomd op de uitsnede die op de telefoon is ingesteld.
 * Ververst elke 5 minuten (het minimum voor complicaties), en vaker als de
 * telefoon bij beweging of huilen beelden pusht. Een tik opent live beeld.
 * Meldt de huildetectie van de Reolink dat de baby huilt, dan krijgt het
 * beeld een rode rand.
 */
class CameraComplicationService : SuspendingComplicationDataSourceService() {

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? {
        if (request.complicationType != ComplicationType.PHOTO_IMAGE) return null
        val bitmap = withContext(Dispatchers.IO) {
            if (!ConfigStore.of(this@CameraComplicationService).hasCamera) null
            else latest(this@CameraComplicationService)
        } ?: return null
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
        /** Lukt zelf ophalen niet, dan mag een ouder gepusht beeld nog. */
        private const val PUSHED_MAX_MS = 30 * 60_000L

        private fun pushedFile(context: Context) = java.io.File(context.filesDir, "frame.jpg")

        /** Een beeld dat de telefoon bij beweging of huilen stuurde (via Bluetooth). */
        fun savePushed(context: Context, jpeg: ByteArray, at: Long) {
            val tmp = java.io.File(context.filesDir, "frame.tmp")
            tmp.writeBytes(jpeg)
            tmp.renameTo(pushedFile(context))
            pushedFile(context).setLastModified(if (at > 0) at else System.currentTimeMillis())
        }

        private fun pushed(context: Context, maxAge: Long): Bitmap? {
            val f = pushedFile(context)
            if (!f.exists() || System.currentTimeMillis() - f.lastModified() > maxAge) return null
            return BitmapFactory.decodeFile(f.path)
        }

        /** Het nieuwste beeld: net gepusht door de telefoon, anders zelf ophalen. */
        fun latest(context: Context): Bitmap? =
            pushed(context, PUSHED_FRESH_MS) ?: snapshot(context) ?: pushed(context, PUSHED_MAX_MS)

        /** Vierkante, ingezoomde snapshot (met rode rand als de baby huilt), of null. */
        fun snapshot(context: Context): Bitmap? {
            val store = ConfigStore.of(context)
            if (!store.hasCamera) return null
            return runCatching { fetch(store) }
                .onFailure { android.util.Log.w(TAG, "snapshot mislukt via ${store.haUrl}", it) }
                .getOrNull()
        }

        private fun fetch(store: ConfigStore): Bitmap? {
            val url = URL("${store.haUrl!!.trimEnd('/')}/api/camera_proxy/${store.cameraEntity}")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = 5_000
                readTimeout = 8_000
                setRequestProperty("Authorization", "Bearer ${store.haToken}")
            }
            try {
                if (conn.responseCode != 200) return null
                val full = conn.inputStream.use { BitmapFactory.decodeStream(it) } ?: return null
                val square = cropSquare(full, store.crop, SIZE)
                return if (isCrying(store)) withCryRing(square) else square
            } finally {
                conn.disconnect()
            }
        }

        private fun isCrying(store: ConfigStore): Boolean {
            val entity = store.cryEntity ?: return false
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


        fun requestUpdate(context: Context) {
            ComplicationDataSourceUpdateRequester
                .create(context, ComponentName(context, CameraComplicationService::class.java))
                .requestUpdateAll()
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
