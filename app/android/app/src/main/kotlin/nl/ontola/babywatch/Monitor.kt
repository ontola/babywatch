package nl.ontola.babywatch

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.LinkedBlockingDeque
import java.util.concurrent.TimeUnit
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.sqrt

/**
 * De babyfoon aan de kant van Android: opnemen (babyfoonstand), afspelen
 * (luisteren) en het alarm als de babyfoon wegvalt. Het netwerk (Iroh) en de
 * logica zitten in Dart; dit deel doet alleen geluid in en uit.
 *
 * Geluid: 8 kHz mono, frames van 20 ms (160 samples), als G.711 µ-law (één
 * byte per sample, 64 kbit/s). Telefoonkwaliteit is genoeg voor een babyfoon
 * en vraagt geen codec.
 */
object Monitor {
    const val RATE = 8000
    const val FRAME = 160

    private val main = Handler(Looper.getMainLooper())
    private lateinit var app: Context

    /** Opname naar Dart: per frame [dBFS als signed byte] + 160 bytes µ-law. */
    private var frames: EventChannel.EventSink? = null

    /** Om Dart te laten weten dat het alarm via de melding is gestopt. */
    var channel: MethodChannel? = null

    fun register(engine: FlutterEngine, ctx: Context) {
        app = ctx.applicationContext
        val messenger = engine.dartExecutor.binaryMessenger
        EventChannel(messenger, "babywatch/monitor/frames").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                frames = events
            }

            override fun onCancel(arguments: Any?) {
                frames = null
            }
        })
        MethodChannel(messenger, "babywatch/monitor").also { channel = it }.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasMic" -> result.success(hasMic())
                // Mag het alarmscherm over alles heen (Android 14+ vraagt toestemming)?
                "fullScreenAllowed" -> result.success(
                    Build.VERSION.SDK_INT < 34 ||
                        app.getSystemService(NotificationManager::class.java).canUseFullScreenIntent(),
                )
                "openFullScreenSettings" -> {
                    if (Build.VERSION.SDK_INT >= 34) {
                        runCatching {
                            app.startActivity(
                                Intent(android.provider.Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT)
                                    .setData(android.net.Uri.parse("package:${app.packageName}"))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                        }
                    }
                    result.success(true)
                }
                // Naam van de telefoon uit de Android-instellingen, anders het model.
                "deviceName" -> result.success(
                    runCatching {
                        android.provider.Settings.Global.getString(
                            app.contentResolver, android.provider.Settings.Global.DEVICE_NAME,
                        )
                    }.getOrNull()?.takeIf { it.isNotBlank() }
                        ?: listOf(android.os.Build.MANUFACTURER.replaceFirstChar { it.uppercase() }, android.os.Build.MODEL)
                            .joinToString(" ").trim(),
                )
                "requestMic" -> MainActivity.requestMic { result.success(it) }
                "startCapture" -> {
                    if (!hasMic()) {
                        result.error("mic", "Geen toegang tot de microfoon", null)
                    } else {
                        MonitorService.start(app, MonitorService.MODE_MONITOR, call.argument<String>("id") ?: "")
                        result.success(true)
                    }
                }
                "stopCapture" -> {
                    MonitorService.stop(app, MonitorService.MODE_MONITOR)
                    result.success(true)
                }
                "startPlayback" -> {
                    MonitorService.start(app, MonitorService.MODE_LISTEN, call.argument<String>("id") ?: "")
                    Player.start()
                    result.success(true)
                }
                "play" -> {
                    (call.arguments as? ByteArray)?.let { Player.push(it) }
                    result.success(null)
                }
                "stopPlayback" -> {
                    Player.stop()
                    MonitorService.stop(app, MonitorService.MODE_LISTEN)
                    result.success(true)
                }
                "startCameraAudio" -> {
                    MonitorService.cameraName = call.argument<String>("name") ?: "de camera"
                    MonitorService.start(app, MonitorService.MODE_CAMERA, call.argument<String>("id") ?: "")
                    result.success(true)
                }
                "playCameraAudio" -> {
                    call.argument<String>("url")?.let { CameraAudio.play(app, it) }
                    result.success(true)
                }
                "pauseCameraAudio" -> {
                    CameraAudio.stop()
                    result.success(true)
                }
                "stopCameraAudio" -> {
                    CameraAudio.stop()
                    MonitorService.stop(app, MonitorService.MODE_CAMERA)
                    result.success(true)
                }
                "alarm" -> {
                    Alarm.set(app, call.argument<Boolean>("on") ?: false, call.argument<String>("text") ?: "")
                    result.success(true)
                }
                // Wat stopte zonder dat iemand dat vroeg, en weer aan moet.
                "lost" -> result.success(MonitorGuard.lost(app))
                "forgetLost" -> {
                    MonitorGuard.dismiss(app)
                    result.success(true)
                }
                "battery" -> result.success(battery())
                else -> result.notImplemented()
            }
        }
    }

    fun hasMic() = app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun battery(): Map<String, Any> {
        val i = app.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val plugged = (i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        val temp = (i?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0) / 10.0
        return mapOf(
            "level" to if (level < 0) -1 else level * 100 / max(scale, 1),
            "charging" to plugged,
            "temperature" to temp,
        )
    }

    /** Vanuit de opnamedraad: naar Dart, op de main thread. */
    fun emit(frame: ByteArray) {
        main.post { frames?.success(frame) }
    }

    fun emitError(message: String) {
        main.post { frames?.error("capture", message, null) }
    }

    // ── µ-law (G.711) ──

    private const val BIAS = 0x84
    private const val CLIP = 32635

    fun encode(sample: Short): Byte {
        var s = sample.toInt()
        val sign = if (s < 0) 0x80 else 0
        if (s < 0) s = -s
        if (s > CLIP) s = CLIP
        s += BIAS
        var exponent = 7
        var mask = 0x4000
        while (exponent > 0 && (s and mask) == 0) {
            exponent--
            mask = mask shr 1
        }
        val mantissa = (s shr (exponent + 3)) and 0x0F
        return (sign or (exponent shl 4) or mantissa).inv().toByte()
    }

    private val decodeTable = ShortArray(256) { i ->
        val u = i.inv() and 0xFF
        val sign = u and 0x80
        val exponent = (u shr 4) and 0x07
        val mantissa = u and 0x0F
        val magnitude = (((mantissa shl 3) + BIAS) shl exponent) - BIAS
        (if (sign != 0) -magnitude else magnitude).toShort()
    }

    fun decode(b: Byte): Short = decodeTable[b.toInt() and 0xFF]
}

/**
 * Houdt opnemen of luisteren in leven met het scherm uit: een
 * voorgrondservice met melding, een wakelock en een wifilock.
 */
class MonitorService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null
    private var recorder: Thread? = null

    @Volatile
    var recording = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Babyfoon", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
        )
        val monitor = modes.contains(MODE_MONITOR)
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        // Alleen camerageluid: een eigen tekst en een knop om te stoppen.
        val cameraOnly = !monitor && !modes.contains(MODE_LISTEN) && modes.contains(MODE_CAMERA)
        val b = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(
                when {
                    monitor -> "Babyfoon staat aan"
                    cameraOnly -> "Je luistert naar $cameraName"
                    else -> "Je luistert naar de babyfoon"
                },
            )
            .setContentText(
                when {
                    monitor -> "Deze telefoon luistert naar de baby."
                    cameraOnly -> "Geluid van de camera, ook met het scherm uit."
                    else -> "Tik om de babyfoon te openen."
                },
            )
            .setContentIntent(open)
            .setOngoing(true)
        if (modes.contains(MODE_CAMERA)) {
            val stop = PendingIntent.getBroadcast(
                this, 3, Intent(this, CameraAudioStopReceiver::class.java), PendingIntent.FLAG_IMMUTABLE,
            )
            b.addAction(Notification.Action.Builder(null, "Camerageluid stoppen", stop).build())
        }
        val n = b.build()
        if (Build.VERSION.SDK_INT >= 30) {
            var type = 0
            if (monitor) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (modes.contains(MODE_LISTEN) || modes.contains(MODE_CAMERA)) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            startForeground(ID, n, type)
        } else {
            startForeground(ID, n)
        }
        if (wake == null) {
            wake = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "babywatch:monitor").apply { acquire() }
        }
        if (wifi == null) {
            @Suppress("DEPRECATION")
            val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
            wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(mode, "babywatch:monitor").apply { acquire() }
        }
        if (monitor && !recording) startRecording()
        if (!monitor && recording) recording = false
        current = this
        return START_NOT_STICKY
    }

    @SuppressLint("MissingPermission")
    private fun startRecording() {
        recording = true
        recorder = Thread {
            val min = AudioRecord.getMinBufferSize(Monitor.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            val rec = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    Monitor.RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    max(min, Monitor.FRAME * 2 * 10),
                )
            } catch (e: Exception) {
                Monitor.emitError("Microfoon niet te openen: ${e.message}")
                recording = false
                return@Thread
            }
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                Monitor.emitError("Microfoon niet beschikbaar")
                rec.release()
                recording = false
                return@Thread
            }
            rec.startRecording()
            val pcm = ShortArray(Monitor.FRAME)
            try {
                while (recording) {
                    var got = 0
                    while (got < Monitor.FRAME && recording) {
                        val n = rec.read(pcm, got, Monitor.FRAME - got)
                        if (n < 0) {
                            Monitor.emitError("Microfoon gaf fout $n")
                            recording = false
                            break
                        }
                        got += n
                    }
                    if (got < Monitor.FRAME) break
                    var sum = 0.0
                    val out = ByteArray(Monitor.FRAME + 1)
                    for (i in 0 until Monitor.FRAME) {
                        val s = pcm[i]
                        sum += s.toDouble() * s
                        out[i + 1] = Monitor.encode(s)
                    }
                    val rms = sqrt(sum / Monitor.FRAME)
                    val db = if (rms < 1) -96.0 else 20 * log10(rms / 32768.0)
                    out[0] = db.coerceIn(-127.0, 0.0).toInt().toByte()
                    Monitor.emit(out)
                }
            } finally {
                rec.stop()
                rec.release()
            }
        }.apply {
            name = "babywatch-mic"
            priority = Thread.MAX_PRIORITY
            start()
        }
    }

    override fun onDestroy() {
        recording = false
        recorder?.join(500)
        wake?.let { if (it.isHeld) it.release() }
        wifi?.let { if (it.isHeld) it.release() }
        if (current === this) current = null
        super.onDestroy()
    }

    companion object {
        const val MODE_MONITOR = "monitor"
        const val MODE_LISTEN = "listen"
        /** Geluid van de camera (videospeler in Flutter) op de achtergrond. */
        const val MODE_CAMERA = "camera"
        var cameraName = "de camera"
        private const val CHANNEL = "monitor"
        private const val ID = 2

        private val modes = mutableSetOf<String>()
        private var current: MonitorService? = null

        /** Staat [mode] aan in dit proces? */
        fun isOn(mode: String) = mode in modes

        fun start(ctx: Context, mode: String, id: String) {
            modes += mode
            try {
                ctx.startForegroundService(Intent(ctx, MonitorService::class.java))
            } catch (e: Exception) {
                modes -= mode
                throw e
            }
            MonitorGuard.started(ctx, mode, id)
        }

        fun stop(ctx: Context, mode: String) {
            modes -= mode
            MonitorGuard.stopped(ctx, mode)
            if (modes.isEmpty()) {
                ctx.stopService(Intent(ctx, MonitorService::class.java))
            } else if (mode == MODE_MONITOR) {
                // Niet opnieuw starten: vanaf de achtergrond mag dat niet
                // met het type microfoon. Alleen de opname stoppen.
                current?.recording = false
            }
        }
    }
}

/**
 * Afspelen met een kleine jitterbuffer: eerst 200 ms verzamelen, bij een gat
 * 20 ms stilte, en loopt de buffer op tot boven 600 ms, dan inhalen.
 */
object Player {
    private const val START_FRAMES = 10
    private const val MAX_FRAMES = 30

    private val queue = LinkedBlockingDeque<ByteArray>()

    @Volatile
    private var running = false
    private var thread: Thread? = null

    fun push(frame: ByteArray) {
        if (!running) return
        queue.offer(frame)
        while (queue.size > MAX_FRAMES) queue.poll()
    }

    fun start() {
        if (running) return
        running = true
        queue.clear()
        thread = Thread {
            val min = AudioTrack.getMinBufferSize(Monitor.RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
            val track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(Monitor.RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build(),
                )
                .setBufferSizeInBytes(max(min, Monitor.FRAME * 2 * 4))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            val pcm = ShortArray(Monitor.FRAME)
            val silence = ShortArray(Monitor.FRAME)
            track.play()
            try {
                var buffering = true
                while (running) {
                    if (buffering) {
                        if (queue.size < START_FRAMES) {
                            track.write(silence, 0, silence.size)
                            continue
                        }
                        buffering = false
                    }
                    val frame = queue.poll(40, TimeUnit.MILLISECONDS)
                    if (frame == null) {
                        track.write(silence, 0, silence.size)
                        buffering = true
                        continue
                    }
                    val n = minOf(frame.size, Monitor.FRAME)
                    for (i in 0 until n) pcm[i] = Monitor.decode(frame[i])
                    for (i in n until Monitor.FRAME) pcm[i] = 0
                    track.write(pcm, 0, Monitor.FRAME)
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
}

/** Luid alarm (alarmkanaal, ook bij stil) met trilling en een melding. */
object Alarm {
    private const val CHANNEL = "monitor_alarm"
    private const val ID = 3
    private var ringtone: Ringtone? = null

    fun set(ctx: Context, on: Boolean, text: String) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        val vibrator = ctx.getSystemService(Vibrator::class.java)
        if (!on) {
            ringtone?.stop()
            ringtone = null
            vibrator?.cancel()
            nm.cancel(ID)
            AlarmActivity.closeAll()
            return
        }
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Babyfoon weg", NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(null, null)
            },
        )
        val open = PendingIntent.getActivity(
            ctx, 0, Intent(ctx, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        // Het alarmscherm, over alles heen (ook vergrendeld).
        val screen = Intent(ctx, AlarmActivity::class.java)
            .putExtra(AlarmActivity.EXTRA_TEXT, text)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val full = PendingIntent.getActivity(
            ctx, 2, screen, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getBroadcast(
            ctx, 1, Intent(ctx, AlarmStopReceiver::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        nm.notify(
            ID,
            Notification.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle("Babyfoon niet bereikbaar")
                .setContentText(text)
                .setCategory(Notification.CATEGORY_ALARM)
                .setContentIntent(full)
                .setFullScreenIntent(full, true)
                .setOngoing(true)
                // Altijd uit te zetten, ook zonder de app te openen.
                .addAction(
                    Notification.Action.Builder(null, "Alarm stoppen", stop).build(),
                )
                .setDeleteIntent(stop)
                .build(),
        )
        // Staat de app voor, dan meteen het scherm tonen; anders doet de
        // full-screen-melding dat.
        runCatching { ctx.startActivity(screen) }
        if (ringtone?.isPlaying == true) return
        val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        ringtone = RingtoneManager.getRingtone(ctx, uri)?.apply {
            audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            if (Build.VERSION.SDK_INT >= 28) isLooping = true
            play()
        }
        vibrator?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 600, 400), 0))
        // Het alarmvolume staat soms op nul: dan in elk geval hoorbaar.
        val audio = ctx.getSystemService(AudioManager::class.java)
        if (audio.getStreamVolume(AudioManager.STREAM_ALARM) == 0) {
            audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM) / 2, 0)
        }
    }
}

/** "Alarm stoppen" in de melding: geluid en trillen uit, en Dart weet het. */
class AlarmStopReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = stop(context)

    companion object {
        fun stop(context: Context) {
            Alarm.set(context, false, "")
            MonitorGuard.dismiss(context)
            Handler(Looper.getMainLooper()).post {
                runCatching { Monitor.channel?.invokeMethod("alarmStopped", null) }
            }
        }
    }
}

/** "Camerageluid stoppen" in de melding: service weg, en Dart zet de speler uit. */
class CameraAudioStopReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        CameraAudio.stop()
        MonitorService.stop(context, MonitorService.MODE_CAMERA)
        Handler(Looper.getMainLooper()).post {
            runCatching { Monitor.channel?.invokeMethod("cameraAudioStopped", null) }
        }
    }
}

/**
 * Camerageluid met de app op de achtergrond: een eigen ExoPlayer die alleen
 * het geluid ophaalt en decodeert, geen video (zuinig, zoals ListenService op
 * het horloge). Op de voorgrond speelt de videospeler van Flutter.
 */
object CameraAudio {
    private val main = Handler(Looper.getMainLooper())
    private var player: androidx.media3.exoplayer.ExoPlayer? = null

    private lateinit var app: Context

    /** Er klinkt een alarm omdat de camera stil blijft. */
    private var alarmed = false

    fun play(ctx: Context, url: String) {
        stop()
        app = ctx.applicationContext
        val p = androidx.media3.exoplayer.ExoPlayer.Builder(app).build()
        player = p
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(androidx.media3.common.C.TRACK_TYPE_VIDEO, true)
            .build()
        p.setAudioAttributes(
            androidx.media3.common.AudioAttributes.Builder()
                .setUsage(androidx.media3.common.C.USAGE_MEDIA)
                .setContentType(androidx.media3.common.C.AUDIO_CONTENT_TYPE_SPEECH)
                .build(),
            false,
        )
        p.addListener(object : androidx.media3.common.Player.Listener {
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                android.util.Log.w("BabywatchCamAudio", "camerageluid haperde", error)
                // Even wachten en opnieuw, tot je stopt of terug bent in de app.
                main.postDelayed({
                    if (player === p) {
                        p.prepare()
                        p.play()
                    }
                }, 5_000)
            }
        })
        p.setMediaItem(androidx.media3.common.MediaItem.fromUri(url))
        p.prepare()
        p.play()
        watch(p)
    }

    /**
     * Blijft de camera stil zonder fout (een antwoord dat niet komt), dan
     * probeert de speler zelf niets meer: opnieuw verbinden. Na een minuut
     * zonder geluid gaat één keer het alarm, want wie slaapt merkt stilte niet.
     */
    private fun watch(p: androidx.media3.exoplayer.ExoPlayer) {
        var silent = 0
        var total = 0
        main.postDelayed(object : Runnable {
            override fun run() {
                if (player !== p) return
                if (p.isPlaying) {
                    silent = 0
                    total = 0
                    if (alarmed) {
                        alarmed = false
                        Alarm.set(app, false, "")
                    }
                } else {
                    silent++
                    total++
                }
                if (total == 12) {
                    alarmed = true
                    Alarm.set(app, true, "Al een minuut geen geluid van ${MonitorService.cameraName}.")
                }
                if (silent >= 3) {
                    silent = 0
                    android.util.Log.w("BabywatchCamAudio", "geen camerageluid, opnieuw verbinden")
                    p.stop()
                    p.prepare()
                    p.play()
                }
                main.postDelayed(this, 5_000)
            }
        }, 5_000)
    }

    fun stop() {
        val p = player ?: return
        player = null
        p.release()
        if (alarmed) {
            alarmed = false
            Alarm.set(app, false, "")
        }
    }
}
