package nl.ontola.babywatch

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Na een update van de app of een herstart van de telefoon draait er niets
 * meer: het horloge en de andere telefoon kunnen deze telefoon dan pas weer
 * bereiken als iemand Babywatch opent. Daarom hier de engine (met de
 * p2p-node) zonder scherm starten, en de dienst die het proces in leven houdt.
 * Alleen als dit toestel al in een gezin zit.
 */
class StartupReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) return
        MonitorGuard.check(context, "start")
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (prefs.getString("flutter.atomicConfig", null).isNullOrEmpty()) return
        Log.i("BabywatchStartup", "${intent.action}: node en sync-dienst starten")
        runCatching { BabyEngine.get(context) }.onFailure { Log.w("BabywatchStartup", "engine starten mislukt", it) }
        runCatching { SyncService.start(context) }.onFailure { Log.w("BabywatchStartup", "sync-dienst starten mislukt", it) }
    }
}
