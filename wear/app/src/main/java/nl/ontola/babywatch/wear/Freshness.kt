package nl.ontola.babywatch.wear

import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter

/**
 * Hoe vers is het camerabeeld? Overal op het horloge dezelfde regel, zodat je
 * een oud beeld nooit voor live aanziet: er staat altijd bij hoe oud het is,
 * en een oud beeld is grijs.
 */
object Freshness {
    /** Ouder dan dit: grijs tekenen. Ruim boven de 5 minuten van de wijzerplaat. */
    const val OLD_MS = 6 * 60_000L

    const val LIVE = 0xFF4ADE80.toInt()
    const val LOADING = 0xFFF5A04A.toInt()
    const val FAILED = 0xFFFF6B6B.toInt()

    fun isOld(at: Long, now: Long = System.currentTimeMillis()) = now - at > OLD_MS

    /** "12 s oud", "3 min oud", "2 uur oud". */
    fun age(at: Long, now: Long = System.currentTimeMillis()): String {
        val s = ((now - at) / 1000).coerceAtLeast(0)
        return when {
            s < 60 -> "$s s oud"
            s < 3600 -> "${s / 60} min oud"
            s < 48 * 3600 -> "${s / 3600} uur oud"
            else -> "${s / 86_400} dagen oud"
        }
    }

    val gray: ColorMatrixColorFilter by lazy {
        ColorMatrixColorFilter(
            ColorMatrix().apply {
                setSaturation(0f)
                postConcat(ColorMatrix().apply { setScale(0.7f, 0.7f, 0.7f, 1f) })
            },
        )
    }
}
