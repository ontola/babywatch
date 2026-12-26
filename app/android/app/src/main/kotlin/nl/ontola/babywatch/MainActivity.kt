package nl.ontola.babywatch

import android.content.Context
import android.net.TrafficStats
import android.os.Process
import android.os.SystemClock
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Vanuit recente apps geeft Android de oude widget-tik opnieuw mee:
        // die mag niet nog een keer loggen.
        val fromHistory = intent.flags and android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if ((fromHistory || savedInstanceState != null) && intent.data?.host == "press") {
            intent = android.content.Intent(this, MainActivity::class.java)
        }
        super.onCreate(savedInstanceState)
        // Met een camera erbij mag Babywatch melden dat de baby huilt.
        val camera = getSharedPreferences("babywatch_camera", MODE_PRIVATE).getString("camera", "").orEmpty()
        if (android.os.Build.VERSION.SDK_INT >= 33 && camera.isNotEmpty() &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    // Meet alleen bij schermwisselingen. Geen periodieke timer die de
    // telefoon zelf wakker houdt. De tellers omvatten ook actieve audio.
    override fun onStop() {
        if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) backgroundStart = Traffic.read()
        super.onStop()
    }

    override fun onStart() {
        super.onStart()
        MonitorGuard.opened(this)
        // Is de sync-dienst weg (door Android gestopt, of vanaf de achtergrond
        // geweigerd), dan mag hij nu de app in beeld is weer starten.
        if (KeepAlive.configured(this) && !SyncService.running) {
            runCatching { SyncService.start(this) }
                .onFailure { android.util.Log.w("BabywatchStartup", "sync-dienst starten mislukt", it) }
        }
        askBackgroundOnce()
        val start = backgroundStart ?: return
        backgroundStart = null
        val end = Traffic.read() ?: return
        if (end.rx < start.rx || end.tx < start.tx) return
        Log.d("BabywatchTraffic", "background_ms=${end.ms - start.ms} rx=${end.rx - start.rx} tx=${end.tx - start.tx}")
    }

    /**
     * Eén keer vragen of Babywatch op de achtergrond mag draaien (een venster
     * van Android, Toestaan of Weigeren). Zonder toestemming weigert Android
     * de sync-dienst zodra het vangnet de app weer start, en kan een telefoon
     * de app daarna bevriezen. Bij Weigeren blijft het vangnet het proberen.
     * Niet als iemand via een knop of melding iets anders komt doen, en niet
     * samen met de vraag over meldingen. Ook niet op Xiaomi: daar opent geen
     * vraag maar een batterijpagina in de instellingen, en die vragen we niet
     * van mensen.
     */
    private fun askBackgroundOnce() {
        if (!KeepAlive.configured(this) || intent.data != null) return
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) return
        if (android.os.Build.MANUFACTURER.equals("xiaomi", ignoreCase = true)) return
        val prefs = getSharedPreferences("babywatch_background", MODE_PRIVATE)
        if (prefs.getBoolean("asked", false)) return
        if (getSystemService(android.os.PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)) return
        runCatching {
            startActivityForResult(
                android.content.Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(android.net.Uri.parse("package:$packageName")),
                ASK_BACKGROUND,
            )
            askedAt = SystemClock.elapsedRealtime()
            prefs.edit().putBoolean("asked", true).apply()
        }.onFailure { Log.w("BabywatchStartup", "vraag over de achtergrond niet te tonen", it) }
    }

    private var askedAt = 0L

    /**
     * Te snel weg om gelezen te zijn (terug naar het beginscherm en de app
     * opnieuw geopend sluit de vraag): dan telt hij niet als gesteld.
     */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != ASK_BACKGROUND || resultCode == RESULT_OK) return
        if (SystemClock.elapsedRealtime() - askedAt > 2_000) return
        getSharedPreferences("babywatch_background", MODE_PRIVATE).edit().remove("asked").apply()
    }

    private data class Traffic(val ms: Long, val rx: Long, val tx: Long) {
        companion object {
            fun read(): Traffic? {
                val uid = Process.myUid()
                val rx = TrafficStats.getUidRxBytes(uid)
                val tx = TrafficStats.getUidTxBytes(uid)
                if (rx < 0 || tx < 0) return null
                return Traffic(SystemClock.elapsedRealtime(), rx, tx)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        current = this
    }

    override fun onPause() {
        if (current === this) current = null
        super.onPause()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == MIC) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED
            micCallbacks.toList().forEach { it(granted) }
            micCallbacks.clear()
        }
    }

    companion object {
        private var backgroundStart: Traffic? = null
        private const val MIC = 7
        private const val ASK_BACKGROUND = 8
        private var current: MainActivity? = null
        private val micCallbacks = mutableListOf<(Boolean) -> Unit>()

        /** Vraagt toegang tot de microfoon; false zonder zichtbaar scherm. */
        fun requestMic(done: (Boolean) -> Unit) {
            val a = current
            if (a == null) {
                done(false)
                return
            }
            if (a.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                done(true)
                return
            }
            micCallbacks += done
            if (micCallbacks.size == 1) {
                val perms = mutableListOf(android.Manifest.permission.RECORD_AUDIO)
                if (android.os.Build.VERSION.SDK_INT >= 33) perms += android.Manifest.permission.POST_NOTIFICATIONS
                a.requestPermissions(perms.toTypedArray(), MIC)
            }
        }
    }

    /** De gedeelde engine: blijft draaien als de app dicht gaat (widget). */
    override fun provideFlutterEngine(context: Context): FlutterEngine = BabyEngine.get(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false
}
