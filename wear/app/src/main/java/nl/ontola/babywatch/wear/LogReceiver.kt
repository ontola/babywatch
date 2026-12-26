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
        // De tegel heeft de tik zelf al vastgelegd en getekend.
        val fromTile = intent.getBooleanExtra(EXTRA_QUEUED, false)
        if (fromTile) {
            SmartButtonComplication.requestUpdateAll(context)
        } else {
            Core.queueTap(context.applicationContext, button)
            vibrate(context, true)
            Core.redraw(context)
        }
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                try {
                    val ok = Core.storeTaps(context.applicationContext)
                    if (!ok) vibrate(context, false)
                    if (fromTile) SmartButtonComplication.requestUpdateAll(context) else Core.redraw(context)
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

    companion object {
        const val EXTRA_BUTTON = "button"
        private const val EXTRA_QUEUED = "queued"

        /**
         * Tik op de tegel: vastleggen en trillen. Opslaan en versturen doet de
         * receiver, want na het tekenen mag Android de tegel stilzetten.
         */
        fun tapFromTile(context: Context, button: WatchButton) {
            Core.queueTap(context, button)
            vibrate(context, true)
            context.sendBroadcast(
                Intent(context, LogReceiver::class.java)
                    .putExtra(EXTRA_BUTTON, button.name)
                    .putExtra(EXTRA_QUEUED, true),
            )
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
    }
}
