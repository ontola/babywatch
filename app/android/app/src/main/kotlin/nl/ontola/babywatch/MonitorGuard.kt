package nl.ontola.babywatch

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.RingtoneManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log

/**
 * Merkt dat de babyfoon of het meeluisteren stopte zonder dat iemand dat
 * vroeg, bijvoorbeeld omdat de telefoon Babywatch sloot. Stil wegvallen is het
 * ergste wat een babyfoon kan doen. Vanaf de achtergrond mag Android de
 * microfoon en het geluid niet weer starten, dus klinkt er een alarm met een
 * knop die het in één tik weer aanzet.
 *
 * Wat aan staat, wordt bewaard. Zolang het draait schuift de app een wekker
 * van Android steeds vooruit; valt de app weg, dan gaat die af.
 */
object MonitorGuard {
    private const val TAG = "BabywatchGuard"
    private const val PREFS = "babywatch_monitor"
    private const val ON = "on."
    private const val LOST = "lost."
    private const val SEEN = "seen"
    private const val CHANNEL = "monitor_lost"
    private const val ID = 5
    private const val BEAT_MS = 60_000L
    private const val WAKE_AFTER_MS = 2 * 60_000L

    /** Zo lang geleden (telefoon uit geweest): geen alarm meer waard. */
    private const val FORGET_MS = 12 * 60 * 60_000L

    private val main = Handler(Looper.getMainLooper())
    private var beating = false

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun modes(ctx: Context, prefix: String): Map<String, String> =
        prefs(ctx).all.filterKeys { it.startsWith(prefix) }
            .entries.associate { it.key.removePrefix(prefix) to it.value.toString() }

    /** [mode] draait nu; [id] zegt welke camera of babyfoon het is. */
    fun started(ctx: Context, mode: String, id: String) {
        val app = ctx.applicationContext
        prefs(app).edit()
            .putString(ON + mode, id)
            .remove(LOST + mode)
            .putLong(SEEN, System.currentTimeMillis())
            .commit()
        if (modes(app, LOST).isEmpty()) hide(app)
        arm(app)
        if (!beating) {
            beating = true
            main.postDelayed({ beat(app) }, BEAT_MS)
        }
    }

    /** [mode] is bewust uitgezet. */
    fun stopped(ctx: Context, mode: String) {
        prefs(ctx).edit().remove(ON + mode).remove(LOST + mode).commit()
        if (modes(ctx, ON).isEmpty()) disarm(ctx)
    }

    private fun beat(app: Context) {
        if (modes(app, ON).isEmpty()) {
            beating = false
            return
        }
        prefs(app).edit().putLong(SEEN, System.currentTimeMillis()).apply()
        arm(app)
        main.postDelayed({ beat(app) }, BEAT_MS)
    }

    /**
     * Zou er iets moeten draaien dat in dit proces niet draait? Dan is de app
     * tussendoor gestopt: alarm. Geeft terug of dat zo was.
     */
    fun check(ctx: Context, why: String): Boolean {
        val lost = takeStopped(ctx, why)
        if (lost.isEmpty()) return false
        show(ctx.applicationContext, lost.keys)
        return true
    }

    /** De app is geopend: geen alarm nodig, Dart zet het weer aan ([lost]). */
    fun opened(ctx: Context) {
        takeStopped(ctx, "app geopend")
        hide(ctx)
    }

    private fun takeStopped(ctx: Context, why: String): Map<String, String> {
        val gone = modes(ctx, ON).filterKeys { !MonitorService.isOn(it) }
        if (gone.isEmpty()) return gone
        val age = System.currentTimeMillis() - prefs(ctx).getLong(SEEN, 0)
        Log.w(TAG, "gestopt zonder verzoek: ${gone.keys}, laatst gezien ${age / 1000} s geleden ($why)")
        val e = prefs(ctx).edit()
        for ((mode, id) in gone) {
            e.remove(ON + mode)
            if (age < FORGET_MS) e.putString(LOST + mode, id)
        }
        e.commit()
        if (modes(ctx, ON).isEmpty()) disarm(ctx)
        return if (age < FORGET_MS) gone else emptyMap()
    }

    /** Wat er weer aan moet, per soort de camera of babyfoon. */
    fun lost(ctx: Context): Map<String, String> = modes(ctx, LOST)

    /** Alarm uit en niet meer proberen weer aan te zetten. */
    fun dismiss(ctx: Context) {
        val e = prefs(ctx).edit()
        for (mode in modes(ctx, LOST).keys) e.remove(LOST + mode)
        e.commit()
        hide(ctx)
    }

    private fun hide(ctx: Context) {
        ctx.getSystemService(NotificationManager::class.java).cancel(ID)
        AlarmActivity.closeAll()
    }

    private fun wake(ctx: Context): PendingIntent = PendingIntent.getBroadcast(
        ctx, 5, Intent(ctx, MonitorGuardReceiver::class.java), PendingIntent.FLAG_IMMUTABLE,
    )

    @SuppressLint("MissingPermission", "ScheduleExactAlarm") // zonder toestemming volgt de tweede poging
    private fun arm(ctx: Context) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        val at = SystemClock.elapsedRealtime() + WAKE_AFTER_MS
        // Op de seconde mag alleen met een aparte toestemming of als de app op
        // de achtergrond mag draaien; anders kiest Android zelf het moment.
        runCatching { am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, wake(ctx)) }
            .recoverCatching { am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, wake(ctx)) }
            .onFailure { Log.w(TAG, "wekker zetten mislukt", it) }
    }

    private fun disarm(ctx: Context) {
        ctx.getSystemService(AlarmManager::class.java).cancel(wake(ctx))
    }

    private fun show(ctx: Context, modes: Set<String>) {
        val monitor = MonitorService.MODE_MONITOR in modes
        val title = if (monitor) "Babyfoon is gestopt" else "Meeluisteren is gestopt"
        val text = if (monitor) {
            "Deze telefoon luistert niet meer naar de baby. Zet de babyfoon weer aan."
        } else {
            "Je hoort de baby niet meer. Zet het geluid weer aan."
        }
        val nm = ctx.getSystemService(NotificationManager::class.java)
        // Het geluid hoort bij de melding en niet bij de app: het gaat door als
        // de telefoon Babywatch meteen weer sluit.
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Babyfoon of meeluisteren gestopt", NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(
                    RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                        ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 600, 400)
            },
        )
        val resume = PendingIntent.getActivity(
            ctx, 6, Intent(ctx, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val screen = PendingIntent.getActivity(
            ctx, 7,
            Intent(ctx, AlarmActivity::class.java)
                .putExtra(AlarmActivity.EXTRA_TITLE, title)
                .putExtra(AlarmActivity.EXTRA_TEXT, text)
                .putExtra(AlarmActivity.EXTRA_RESUME, true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getBroadcast(
            ctx, 1, Intent(ctx, AlarmStopReceiver::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val n = Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(text)
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(resume)
            .setFullScreenIntent(screen, true)
            .addAction(Notification.Action.Builder(null, "Weer aanzetten", resume).build())
            // Altijd uit te zetten, ook zonder de app te openen.
            .addAction(Notification.Action.Builder(null, "Alarm stoppen", stop).build())
            .setDeleteIntent(stop)
            .build()
        n.flags = n.flags or Notification.FLAG_INSISTENT
        val audio = ctx.getSystemService(AudioManager::class.java)
        runCatching {
            if (audio.getStreamVolume(AudioManager.STREAM_ALARM) == 0) {
                audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM) / 2, 0)
            }
        }
        nm.notify(ID, n)
    }
}

/** De wekker ging af: draait wat aan hoort te staan nog? */
class MonitorGuardReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        MonitorGuard.check(context, "wekker")
        KeepAlive.ensure(context, "wekker")
    }
}
