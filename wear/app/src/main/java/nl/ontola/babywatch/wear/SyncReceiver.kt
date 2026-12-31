package nl.ontola.babywatch.wear

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Een korte sync-sessie op de achtergrond. Via een broadcast met goAsync blijft
 * het proces wakker (Samsung bevriest het anders midden in de sync) tot de
 * sessie klaar is en het proces, als er niets meer open staat, zelf stopt.
 */
class SyncReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val why = intent.getStringExtra(EXTRA_WHY) ?: "?"
        val sync = intent.getBooleanExtra(EXTRA_SYNC, true)
        val app = context.applicationContext
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                if (sync) withTimeoutOrNull(Core.SESSION_MAX_MS) { Core.sync(app, why) }
                Core.stopIfIdle(app)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        private const val EXTRA_WHY = "why"
        private const val EXTRA_SYNC = "sync"

        /** Sync-sessie starten; met [sync] = false alleen stoppen als alles dicht is. */
        fun send(context: Context, why: String, sync: Boolean = true) {
            context.sendBroadcast(
                Intent(context, SyncReceiver::class.java)
                    .putExtra(EXTRA_WHY, why)
                    .putExtra(EXTRA_SYNC, sync),
            )
        }

        /** Vangnet: syncen als dat al lang niet gebeurd is. */
        fun ifStale(context: Context, why: String, maxAgeMs: Long = Core.SAFETY_SYNC_MS) {
            val now = System.currentTimeMillis()
            // Al bezig, of net klaar: niet nog een sessie (de watchface vraagt
            // na een herstart alle complicaties tegelijk opnieuw op).
            if (Core.busy.get() > 0 && Core.peerRunning) return
            if (now - Core.lastSessionEnd(context) < 60_000L) return
            if (now - Core.lastSyncAttempt(context) > maxAgeMs) send(context, why)
        }
    }
}
