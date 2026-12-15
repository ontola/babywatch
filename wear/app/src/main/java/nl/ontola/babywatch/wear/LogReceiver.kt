package nl.ontola.babywatch.wear

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.VibrationEffect
import android.os.VibratorManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import uniffi.babywatch_core.WatchButton

/** Een tik op een slimme knop: loggen, kort trillen, knoppen bijwerken. */
class LogReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val button = intent.getStringExtra(EXTRA_BUTTON)
            ?.let { runCatching { WatchButton.valueOf(it) }.getOrNull() } ?: return
        // Een sync die net klaar is mag het proces niet stoppen tijdens deze tik.
        Core.busy.incrementAndGet()
        // Eerst vastleggen, dan springt de knop naar nul en trilt hij. Opslaan
        // in de store en versturen gebeurt daarna op de achtergrond.
        Core.queueTap(context.applicationContext, button)
        vibrate(context, true)
        SmartButtonComplication.requestUpdateAll(context)
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                try {
                    val ok = Core.storeTaps(context.applicationContext)
                    if (!ok) vibrate(context, false)
                    SmartButtonComplication.requestUpdateAll(context)
                    if (ok) Core.sync(context.applicationContext, "tik")
                } finally {
                    Core.busy.decrementAndGet()
                }
                Core.stopIfIdle(context.applicationContext)
            } finally {
                pending.finish()
            }
        }
    }

    private fun vibrate(context: Context, ok: Boolean) {
        val vibrator = context.getSystemService(VibratorManager::class.java)?.defaultVibrator ?: return
        val effect = if (ok) {
            VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK)
        } else {
            // Dubbel zoemen: nog niet opgeslagen, het horloge probeert het opnieuw.
            VibrationEffect.createWaveform(longArrayOf(0, 80, 80, 80), -1)
        }
        vibrator.vibrate(effect)
    }

    companion object {
        const val EXTRA_BUTTON = "button"
    }
}
