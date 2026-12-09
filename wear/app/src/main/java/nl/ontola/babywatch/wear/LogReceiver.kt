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
        // Optimistisch: de knop springt meteen naar nul en trilt, het opslaan
        // en versturen gebeurt daarna op de achtergrond.
        Core.pending[button] = System.currentTimeMillis()
        vibrate(context, true)
        SmartButtonComplication.requestUpdateAll(context)
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val ok = Core.press(context.applicationContext, button)
                Core.pending.remove(button)
                if (!ok) vibrate(context, false)
                SmartButtonComplication.requestUpdateAll(context)
                if (ok) Core.sync(context.applicationContext, "tik")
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
            // Dubbel zoemen: niet opgeslagen.
            VibrationEffect.createWaveform(longArrayOf(0, 80, 80, 80), -1)
        }
        vibrator.vibrate(effect)
    }

    companion object {
        const val EXTRA_BUTTON = "button"
    }
}
