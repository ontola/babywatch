package nl.ontola.babywatch

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Houdt het app-proces in leven als Babywatch naar de achtergrond gaat, zodat
 * de p2p-node (Rust, Iroh) blijft draaien en het horloge altijd kan syncen.
 * Normaal draait de node al in dit proces. Heeft Android het proces gestopt
 * (bijvoorbeeld bij te weinig geheugen) en deze dienst daarna teruggezet, dan
 * start de dienst de node zelf. Een kleine, stille melding is de prijs die
 * Android hiervoor vraagt.
 */
class SyncService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Sync met horloge", NotificationManager.IMPORTANCE_MIN).apply {
                setShowBadge(false)
            },
        )
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val n = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Babywatch synct met je horloge")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        // Zet Android de dienst zelf terug, dan kan het dit weigeren. Dat mag de
        // app niet laten crashen: de node en de huilmeldingen starten dan toch.
        runCatching {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ID, n)
            }
        }.onSuccess {
            running = true
            KeepAlive.resumed(this)
        }.onFailure {
            Log.w("BabywatchStartup", "melding op de voorgrond geweigerd", it)
            KeepAlive.paused(this)
        }
        MonitorGuard.check(this, "dienst gestart")
        // Luistert naar beweging en huilen van de babycamera.
        CameraEvents.start(this)
        startNode()
        KeepAlive.schedule(this)
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    /** Zonder engine leek alles te werken, maar synchroniseerde er niets. */
    private fun startNode() {
        if (!KeepAlive.configured(this)) return
        runCatching { BabyEngine.get(this) }
            .onFailure { Log.w("BabywatchStartup", "engine starten mislukt", it) }
    }

    companion object {
        private const val CHANNEL = "sync"
        private const val ID = 1

        /** Draait de dienst op de voorgrond? Anders kan Android de app bevriezen. */
        @Volatile
        var running = false
            private set

        fun start(context: Context) {
            context.startForegroundService(Intent(context, SyncService::class.java))
        }
    }
}
