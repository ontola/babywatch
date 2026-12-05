package nl.ontola.babywatch.wear

import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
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
 * Ververst elke 5 minuten (het minimum voor complicaties) en na een tik.
 */
class CameraComplicationService : SuspendingComplicationDataSourceService() {

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? {
        if (request.complicationType != ComplicationType.PHOTO_IMAGE) return null
        val store = ConfigStore(this)
        if (!store.hasCamera) return null
        val bitmap = withContext(Dispatchers.IO) { runCatching { fetch(store) }.getOrNull() } ?: return null
        return PhotoImageComplicationData.Builder(
            Icon.createWithBitmap(bitmap),
            PlainComplicationText.Builder("Babycamera").build(),
        ).build()
    }

    override fun getPreviewData(type: ComplicationType): ComplicationData? = null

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
            return cropSquare(full, store.crop, SIZE)
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        /** Watchface is 450 bij 450. */
        const val SIZE = 450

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
