package nl.ontola.babywatch.wear

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.VibratorManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import uniffi.babywatch_core.AppLink
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.math.max

/** Waar het horloge naar luistert. */
sealed class ListenSource {
    /** Een telefoon in babyfoonstand, rechtstreeks over Iroh. */
    data class Monitor(val node: String, val name: String) : ListenSource()

    /** Het geluid van de babycamera (RTSP van de Reolink, of HLS van HA). */
    data object Camera : ListenSource()
}

enum class ListenPhase { Connecting, Live, Lost }

/** Toestand van het meeluisteren, voor het scherm. */
object Listening {
    @Volatile var source: ListenSource? = null
    @Volatile var phase = ListenPhase.Connecting

    /** Laatste toestand van de babyfoon: quiet, noise of crying. */
    @Volatile var sound: String? = null

    /** Er gaat een alarm af (babyfoon weg) dat nog niet is weggedrukt. */
    @Volatile var alarm = false
    @Volatile var error: String? = null

    private val main = Handler(Looper.getMainLooper())
    private val watchers = CopyOnWriteArrayList<() -> Unit>()

    fun watch(f: () -> Unit) = watchers.add(f)
    fun unwatch(f: () -> Unit) = watchers.remove(f)
    fun changed() = main.post { watchers.forEach { it() } }

    fun label(): String {
        val src = source ?: return ""
        error?.let { return it }
        return when (src) {
            is ListenSource.Camera -> when (phase) {
                ListenPhase.Live -> "Camera, live"
                ListenPhase.Lost -> "Camera haperde, opnieuw…"
                ListenPhase.Connecting -> "Camera verbinden…"
            }
            is ListenSource.Monitor -> when (phase) {
                ListenPhase.Connecting -> "${src.name} verbinden…"
                ListenPhase.Lost -> "${src.name} geeft geen teken!"
                ListenPhase.Live -> "${src.name}: " + when (sound) {
                    "crying" -> "huilt"
                    "noise" -> "geluid"
                    else -> "stil"
                }
            }
        }
    }
}

/**
 * Meeluisteren op het horloge, ook met het scherm uit: een voorgronddienst
 * (mediaPlayback) met een doorlopende activiteit op de wijzerplaat.
 *
 * - **Babyfoon**: het horloge belt de babyfoon zelf over Iroh (app-stroom
 *   `babywatch/monitor/1`, zoals de telefoon), vraagt om geluid en speelt de
 *   µ-law-pakketjes af. Elke seconde komt er een hartslag; blijft die 10
 *   seconden weg, dan trilt het horloge door tot je het alarm uitzet of de
 *   babyfoon terug is.
 * - **Camera**: alleen het geluid van de live-stream; het beeld wordt niet
 *   gedecodeerd. Daarvoor houdt het horloge de wifi aan.
 *
 * Batterij: de dienst draait alleen zolang je luistert, en stopt bij Stop
 * (scherm, melding) of als de babyfoon bewust wordt uitgezet.
 */
class ListenService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null
    private var link: AppLink? = null
    private var speaker: UlawSpeaker? = null
    private var player: ExoPlayer? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifi: ConnectivityManager.NetworkCallback? = null
    private var alarmDismissed = false
    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                end()
                stopSelf()
            }
            ACTION_ALARM_OFF -> {
                alarmDismissed = true
                setAlarm(false)
            }
            else -> {
                val src = when (intent?.getStringExtra(EXTRA_KIND)) {
                    "camera" -> ListenSource.Camera
                    "monitor" -> ListenSource.Monitor(
                        intent.getStringExtra(EXTRA_NODE) ?: return START_NOT_STICKY,
                        intent.getStringExtra(EXTRA_NAME) ?: "Babyfoon",
                    )
                    else -> return START_NOT_STICKY
                }
                begin(src)
            }
        }
        return START_NOT_STICKY
    }

    private fun begin(src: ListenSource) {
        end()
        Listening.source = src
        Listening.phase = ListenPhase.Connecting
        Listening.sound = null
        Listening.error = null
        alarmDismissed = false
        Core.listening = true
        foreground()
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "babywatch:listen")
            .apply { acquire(12 * 3_600_000L) }
        when (src) {
            is ListenSource.Monitor -> job = scope.launch { listenToMonitor(src) }
            is ListenSource.Camera -> listenToCamera()
        }
        Listening.changed()
    }

    /** Alles stoppen: verbinding, geluid, alarm, wifi en wake lock. */
    private fun end() {
        job?.cancel()
        job = null
        link?.let { l -> runCatching { l.hangUp() } }
        link = null
        speaker?.stop()
        speaker = null
        player?.release()
        player = null
        releaseWifi()
        setAlarm(false)
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        Listening.source = null
        Core.listening = false
        Listening.changed()
    }

    override fun onDestroy() {
        end()
        scope.cancel()
        SyncReceiver.send(this, "luisteren gestopt", sync = false)
        super.onDestroy()
    }

    // ---- Babyfoon ------------------------------------------------------

    private suspend fun listenToMonitor(src: ListenSource.Monitor) = kotlinx.coroutines.coroutineScope {
        val node = Core.appNode(this@ListenService)
        if (node == null) {
            Listening.error = "Horloge is nog niet gekoppeld"
            Listening.changed()
            return@coroutineScope
        }
        val out = UlawSpeaker().also { speaker = it; it.start() }
        val startedAt = System.currentTimeMillis()
        var lastBeat = 0L
        var wasLive = false
        var attempt = 0

        // Waakhond: geen hartslag is alarm, net als op de telefoon.
        launch {
            while (isActive) {
                delay(1_000)
                val now = System.currentTimeMillis()
                val silent = lastBeat == 0L || now - lastBeat > LOST_AFTER_MS
                if (silent && wasLive && Listening.phase != ListenPhase.Lost) {
                    Listening.phase = ListenPhase.Lost
                    Listening.changed()
                    updateNotification()
                }
                if (Listening.phase == ListenPhase.Lost && !alarmDismissed && !Listening.alarm) setAlarm(true)
                if (!wasLive && now - startedAt > 20_000 && Listening.error == null) {
                    Listening.error = "${src.name} niet bereikbaar"
                    Listening.changed()
                }
                // Lang stil met een open verbinding: opnieuw bellen.
                if (lastBeat > 0 && now - lastBeat > 2 * LOST_AFTER_MS) link?.let { runCatching { it.hangUp() } }
            }
        }

        while (isActive) {
            val l = runCatching { AppLink.dial(node, src.node, MONITOR_CHANNEL) }
                .onFailure { Log.w(TAG, "babyfoon bellen mislukt: ${it.message}") }
                .getOrNull()
            if (l == null) {
                delay(BACKOFF_MS[attempt.coerceAtMost(BACKOFF_MS.size - 1)])
                attempt++
                continue
            }
            link = l
            attempt = 0
            runCatching { l.sendMessage(JSONObject().put("listen", true).toString().toByteArray()) }
            val audio = launch {
                while (isActive) {
                    val d = runCatching { l.nextDatagram() }.getOrNull() ?: break
                    // [1][volgnummer u16][160 bytes µ-law]
                    if (d.size > 3 && d[0].toInt() == 1) out.push(d.copyOfRange(3, d.size))
                }
            }
            while (isActive) {
                val m = runCatching { l.nextMessage() }.getOrNull() ?: break
                val j = runCatching { JSONObject(String(m)) }.getOrNull() ?: continue
                when (j.optString("t")) {
                    "bye" -> {
                        // Bewust uitgezet: geen alarm, gewoon stoppen.
                        Log.i(TAG, "babyfoon uitgezet")
                        main.post {
                            Buzz.tick(this@ListenService)
                            end()
                            stopSelf()
                        }
                        return@coroutineScope
                    }
                    "hb" -> {
                        lastBeat = System.currentTimeMillis()
                        val before = Listening.sound
                        val now = j.optString("state", "quiet")
                        Listening.sound = now
                        Listening.error = null
                        if (Listening.phase != ListenPhase.Live) {
                            val back = Listening.phase == ListenPhase.Lost
                            Listening.phase = ListenPhase.Live
                            wasLive = true
                            alarmDismissed = false
                            setAlarm(false)
                            if (back) Buzz.tick(this@ListenService)
                        }
                        if (now == "crying" && before != null && before != "crying") Buzz.cry(this@ListenService)
                        if (before != now) updateNotification()
                        Listening.changed()
                    }
                }
            }
            audio.cancel()
            runCatching { l.hangUp() }
            link = null
            delay(BACKOFF_MS[0])
        }
    }

    // ---- Camera ----------------------------------------------------------

    private fun listenToCamera() {
        val store = ConfigStore.of(this)
        holdWifi()
        val live = store.liveUrl
        when {
            live != null -> playAudio(live)
            store.hasHa && !store.cameraEntity.isNullOrEmpty() ->
                HaStream.request(store) { url, error ->
                    main.post {
                        if (Listening.source != ListenSource.Camera) return@post
                        if (url != null) playAudio(url) else {
                            Listening.error = error
                            Listening.changed()
                        }
                    }
                }
            else -> {
                Listening.error = "Geen camera ingesteld"
                Listening.changed()
            }
        }
    }

    private fun playAudio(url: String) {
        val p = ExoPlayer.Builder(this).build()
        player = p
        // Alleen geluid: de videosporen niet ophalen of decoderen.
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, true)
            .build()
        p.setAudioAttributes(
            androidx.media3.common.AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                .build(),
            false,
        )
        p.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY) {
                    Listening.phase = ListenPhase.Live
                    Listening.error = null
                    Listening.changed()
                    updateNotification()
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                Log.w(TAG, "camerageluid haperde", error)
                Listening.phase = ListenPhase.Lost
                Listening.changed()
                // Even wachten en opnieuw; de dienst stopt alleen op Stop.
                main.postDelayed({
                    if (player === p) {
                        p.prepare()
                        p.play()
                    }
                }, 5_000)
            }
        })
        p.setMediaItem(MediaItem.fromUri(url))
        p.prepare()
        p.play()
    }

    /**
     * Wear OS zet de wifi uit zodra de telefoon via Bluetooth bereikbaar is.
     * De camera staat op het thuisnetwerk: vraag de wifi aan zolang we
     * luisteren, en laat het proces die gebruiken.
     */
    private fun holdWifi() {
        val cm = getSystemService(ConnectivityManager::class.java)
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
            }

            override fun onLost(network: Network) {
                cm.bindProcessToNetwork(null)
            }
        }
        wifi = cb
        runCatching {
            cm.requestNetwork(
                NetworkRequest.Builder()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .build(),
                cb,
            )
        }.onFailure { Log.w(TAG, "wifi aanvragen mislukt", it) }
    }

    private fun releaseWifi() {
        val cb = wifi ?: return
        wifi = null
        val cm = getSystemService(ConnectivityManager::class.java)
        runCatching { cm.unregisterNetworkCallback(cb) }
        cm.bindProcessToNetwork(null)
    }

    // ---- Alarm -----------------------------------------------------------

    /** Babyfoon weg: blijven trillen tot hij terug is of je het uitzet. */
    private fun setAlarm(on: Boolean) {
        if (Listening.alarm == on) return
        Listening.alarm = on
        val vibrator = getSystemService(VibratorManager::class.java)?.defaultVibrator
        if (on) {
            val effect = VibrationEffect.createWaveform(longArrayOf(0, 700, 500), intArrayOf(0, 255, 0), 0)
            if (android.os.Build.VERSION.SDK_INT >= 33) {
                vibrator?.vibrate(
                    effect,
                    android.os.VibrationAttributes.createForUsage(android.os.VibrationAttributes.USAGE_ALARM),
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator?.vibrate(
                    effect,
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build(),
                )
            }
        } else {
            vibrator?.cancel()
        }
        updateNotification()
        Listening.changed()
    }

    // ---- Melding en doorlopende activiteit -------------------------------

    private fun notification(): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Meeluisteren", NotificationManager.IMPORTANCE_LOW),
        )
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, ListenActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, ListenService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        val text = Listening.label()
        val b = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_volume_up)
            .setContentTitle("Meeluisteren")
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .addAction(0, "Stop", stop)
        if (Listening.alarm) {
            val off = PendingIntent.getService(
                this, 2, Intent(this, ListenService::class.java).setAction(ACTION_ALARM_OFF), PendingIntent.FLAG_IMMUTABLE,
            )
            b.addAction(0, "Alarm uit", off)
        }
        // Een icoontje op de wijzerplaat; tik brengt je terug naar het scherm.
        OngoingActivity.Builder(this, NOTIFICATION_ID, b)
            .setStaticIcon(R.drawable.ic_volume_up)
            .setTouchIntent(open)
            .setStatus(Status.Builder().addTemplate(text.ifEmpty { "Meeluisteren" }).build())
            .build()
            .apply(this)
        return b.build()
    }

    private fun foreground() {
        startForeground(NOTIFICATION_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
    }

    private fun updateNotification() = main.post {
        if (Listening.source == null) return@post
        runCatching { getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification()) }
    }

    companion object {
        private const val TAG = "BabywatchListen"
        const val MONITOR_CHANNEL = "babywatch/monitor/1"
        private const val CHANNEL = "listen"
        private const val NOTIFICATION_ID = 21
        private const val LOST_AFTER_MS = 10_000L
        private val BACKOFF_MS = longArrayOf(2_000, 4_000, 8_000, 10_000)
        private const val ACTION_STOP = "stop"
        private const val ACTION_ALARM_OFF = "alarm_off"
        private const val EXTRA_KIND = "kind"
        private const val EXTRA_NODE = "node"
        private const val EXTRA_NAME = "name"

        fun listen(context: Context, src: ListenSource) {
            val i = Intent(context, ListenService::class.java)
            when (src) {
                is ListenSource.Camera -> i.putExtra(EXTRA_KIND, "camera")
                is ListenSource.Monitor -> i.putExtra(EXTRA_KIND, "monitor")
                    .putExtra(EXTRA_NODE, src.node).putExtra(EXTRA_NAME, src.name)
            }
            context.startForegroundService(i)
        }

        fun stop(context: Context) {
            if (Listening.source == null) return
            context.startService(Intent(context, ListenService::class.java).setAction(ACTION_STOP))
        }

        fun alarmOff(context: Context) {
            context.startService(Intent(context, ListenService::class.java).setAction(ACTION_ALARM_OFF))
        }
    }
}

/**
 * Speelt de µ-law van de babyfoon af (8 kHz mono, 20 ms per pakketje), met
 * een kleine buffer tegen haperen. Zelfde aanpak als op de telefoon.
 */
class UlawSpeaker {
    private val queue = LinkedBlockingQueue<ByteArray>()
    @Volatile private var running = false
    private var thread: Thread? = null

    fun push(frame: ByteArray) {
        if (!running) return
        queue.offer(frame)
        while (queue.size > MAX_FRAMES) queue.poll()
    }

    fun start() {
        if (running) return
        running = true
        thread = Thread {
            val min = AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
            val track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build(),
                )
                .setBufferSizeInBytes(max(min, FRAME * 2 * 4))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            val pcm = ShortArray(FRAME)
            track.play()
            try {
                var buffering = true
                while (running) {
                    if (buffering) {
                        // Stil wachten zonder de cpu te laten draaien.
                        val first = queue.poll(200, TimeUnit.MILLISECONDS) ?: continue
                        queue.offer(first)
                        if (queue.size < START_FRAMES) {
                            Thread.sleep(20)
                            continue
                        }
                        buffering = false
                    }
                    val frame = queue.poll(60, TimeUnit.MILLISECONDS)
                    if (frame == null) {
                        buffering = true
                        continue
                    }
                    val n = minOf(frame.size, FRAME)
                    for (i in 0 until n) pcm[i] = DECODE[frame[i].toInt() and 0xFF]
                    for (i in n until FRAME) pcm[i] = 0
                    track.write(pcm, 0, FRAME)
                }
            } finally {
                track.stop()
                track.release()
            }
        }.apply {
            name = "babywatch-speaker"
            priority = Thread.MAX_PRIORITY
            start()
        }
    }

    fun stop() {
        running = false
        thread?.join(500)
        thread = null
        queue.clear()
    }

    companion object {
        const val RATE = 8000
        const val FRAME = 160
        private const val START_FRAMES = 10
        private const val MAX_FRAMES = 25
        private const val BIAS = 0x84

        private val DECODE = ShortArray(256) { i ->
            val u = i.inv() and 0xFF
            val sign = u and 0x80
            val exponent = (u shr 4) and 0x07
            val mantissa = u and 0x0F
            val magnitude = (((mantissa shl 3) + BIAS) shl exponent) - BIAS
            (if (sign != 0) -magnitude else magnitude).toShort()
        }
    }
}
