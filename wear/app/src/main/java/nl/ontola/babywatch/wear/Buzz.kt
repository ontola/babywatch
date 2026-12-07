package nl.ontola.babywatch.wear

import android.content.Context
import android.os.VibrationEffect
import android.os.VibratorManager

/** Trillen op het horloge. */
object Buzz {
    /** De baby huilt: drie stevige tikken, goed te voelen in je slaap. */
    fun cry(context: Context) {
        val vibrator = context.getSystemService(VibratorManager::class.java)?.defaultVibrator ?: return
        val timings = longArrayOf(0, 400, 200, 400, 200, 400)
        val amps = intArrayOf(0, 255, 0, 255, 0, 255)
        vibrator.vibrate(VibrationEffect.createWaveform(timings, amps, -1))
    }

    /** Kort tikje: de babyfoon is terug, of bewust uitgezet. */
    fun tick(context: Context) {
        val vibrator = context.getSystemService(VibratorManager::class.java)?.defaultVibrator ?: return
        vibrator.vibrate(VibrationEffect.createOneShot(120, VibrationEffect.DEFAULT_AMPLITUDE))
    }
}
