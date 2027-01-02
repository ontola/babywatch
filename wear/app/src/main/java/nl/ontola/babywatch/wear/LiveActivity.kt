package nl.ontola.babywatch.wear

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import android.view.Gravity
import android.view.TextureView
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.WebSocket

/**
 * Het hoofdscherm op het horloge, ingedeeld als de wijzerplaat: het
 * camerabeeld schermvullend op de achtergrond en onderin de drie knoppen.
 * Hier is het beeld live, met een knop voor het geluid: RTSP rechtstreeks van de Reolink, of de
 * HLS-stream van Home Assistant. Streamt alleen zolang dit scherm open is.
 *
 * Tot het live beeld er is, staat het laatste losse beeld er, donkerder en met
 * de leeftijd erbij. "Live" staat er alleen als er net nog een beeld binnenkwam.
 */
class LiveActivity : Activity() {
    private var scope: CoroutineScope? = null
    private var player: ExoPlayer? = null
    private var socket: WebSocket? = null
    private var retry: Job? = null
    private lateinit var screen: LiveScreen
    private lateinit var crop: FloatArray

    /** Laatste beeld uit de stream; gezet vanaf de afspeeldraad. */
    @Volatile private var lastFrame = 0L
    private var startedAt = 0L
    private var liveAt = 0L
    private var failures = 0
    private var error: String? = null
    private val onListening: () -> Unit = { if (hasStream) screen.sound(Listening.source == ListenSource.Camera) }
    private var hasStream = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        screen = LiveScreen(this)
        setContentView(screen)
        screen.onTap = ::tap
        screen.more.setOnClickListener {
            startActivity(Intent(this, MainActivity::class.java).putExtra(MainActivity.EXTRA_STATUS, true))
        }
    }

    override fun onStart() {
        super.onStart()
        Core.visible.incrementAndGet()
        val store = ConfigStore.of(this)
        crop = store.crop
        val s = MainScope().also { scope = it }
        SyncReceiver.ifStale(this, "app open", 30_000L)
        s.launch {
            while (isActive) {
                screen.faces(withContext(Dispatchers.IO) { Core.faces(applicationContext) })
                delay(5_000)
            }
        }
        val stream = store.liveUrl != null || (store.hasHa && !store.cameraEntity.isNullOrEmpty())
        hasStream = stream
        // Zelfde knop als op de telefoon: geluid aan is ook doorluisteren met
        // het scherm uit (de luisterdienst), en standaard is het uit. Zonder
        // camera: een babyfoon kiezen.
        screen.listen.setOnClickListener {
            when {
                !stream -> startActivity(Intent(this, ListenActivity::class.java))
                Listening.source == ListenSource.Camera -> ListenService.stop(this)
                else -> {
                    ListenService.listen(this, ListenSource.Camera)
                    android.widget.Toast.makeText(this, R.string.keeps_listening, android.widget.Toast.LENGTH_SHORT).show()
                }
            }
        }
        Listening.watch(onListening)
        if (!stream) {
            screen.noCamera()
            screen.listen.setImageResource(R.drawable.ic_mic)
            screen.listen.contentDescription = "Babyfoon kiezen"
            return
        }
        onListening()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        liveAt = SystemClock.elapsedRealtime()
        s.launch { still(store) }
        connect()
        s.launch {
            while (isActive) {
                watch()
                delay(500)
            }
        }
    }

    override fun onStop() {
        super.onStop()
        Listening.unwatch(onListening)
        Core.visible.decrementAndGet()
        SyncReceiver.send(this, "live dicht", sync = false)
        // De app kan een nieuwer beeld bewaard hebben dan de tegel laat zien.
        BabyTileService.requestUpdate(applicationContext)
        scope?.cancel()
        scope = null
        socket?.cancel()
        socket = null
        player?.release()
        player = null
        // Niet op de achtergrond blijven streamen.
        finish()
    }

    /** Tik op een knop: meteen tonen, opslaan en versturen gaat daarna vanzelf. */
    private fun tap(button: uniffi.babywatch_core.WatchButton) {
        LogReceiver.tapFromTile(applicationContext, button)
        Core.quickFaces(applicationContext)?.let { screen.faces(it) }
        BabyTileService.requestUpdate(applicationContext)
    }

    /** Het bewaarde beeld meteen, en een vers los beeld als dat sneller is dan de stream. */
    private suspend fun still(store: ConfigStore) {
        suspend fun show() = withContext(Dispatchers.IO) {
            CameraComplicationService.newestSaved(applicationContext)?.let { f ->
                BitmapFactory.decodeFile(f.path)?.let { it to f.lastModified() }
            }
        }?.also { (bmp, at) -> screen.still(bmp, at) }
        val at = show()?.second ?: 0L
        if (store.hasCamera && System.currentTimeMillis() - at > 20_000) {
            val fresh = withContext(Dispatchers.IO) { CameraComplicationService.snapshot(applicationContext) }
            if (fresh != null) show()
        }
    }

    private fun connect() {
        retry = null
        startedAt = SystemClock.elapsedRealtime()
        lastFrame = 0L
        val store = ConfigStore.of(this)
        val live = store.liveUrl
        if (live != null) {
            play(live)
            return
        }
        socket?.cancel()
        var mine: WebSocket? = null
        mine = HaStream.request(store) { url, err ->
            runOnUiThread {
                // Een antwoord op een eerdere poging telt niet meer.
                if (scope == null || socket !== mine) return@runOnUiThread
                if (url != null) play(url) else failed(err ?: "Camera niet bereikbaar")
            }
        }
        socket = mine
    }

    /** Opnieuw verbinden, steeds met wat meer tijd ertussen. */
    private fun failed(why: String) {
        if (retry != null) return
        error = why
        failures++
        player?.stop()
        retry = scope?.launch {
            delay((2_000L shl (failures - 1).coerceAtMost(4)).coerceAtMost(30_000L))
            connect()
        }
    }

    private fun play(url: String) {
        Log.i(TAG, "live: ${url.replace(Regex("//[^@/]*@"), "//")}")
        // Bij opnieuw verbinden dezelfde speler: dan blijft het laatste beeld staan.
        val p = player ?: ExoPlayer.Builder(this).build().also { new ->
            player = new
            // Het geluid komt van de luisterdienst; hier alleen het beeld ophalen.
            new.trackSelectionParameters = new.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
                .build()
            new.setVideoTextureView(screen.video)
            new.setVideoFrameMetadataListener { _, _, _, _ -> lastFrame = SystemClock.elapsedRealtime() }
            new.addListener(object : Player.Listener {
                override fun onVideoSizeChanged(size: VideoSize) = screen.zoom(size.width, size.height, crop)

                override fun onRenderedFirstFrame() {
                    lastFrame = SystemClock.elapsedRealtime()
                }

                override fun onPlayerError(error: PlaybackException) {
                    Log.w(TAG, "afspelen mislukt", error)
                    failed("Camera niet bereikbaar")
                }
            })
        }
        p.setMediaItem(MediaItem.fromUri(url))
        p.prepare()
        p.play()
    }

    /** Kijkt of er echt beelden binnenkomen; een speler die hapert meldt dat zelf niet. */
    private fun watch() {
        val now = SystemClock.elapsedRealtime()
        val frame = lastFrame
        if (frame > 0 && now - frame < STALL_MS && retry == null) {
            failures = 0
            error = null
            liveAt = now
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            screen.live()
            return
        }
        screen.waiting(error)
        val silent = now - maxOf(frame, startedAt)
        if (retry == null && silent > (if (frame > 0) RECONNECT_MS else CONNECT_MS)) failed("Camera antwoordt niet")
        // Lukt het maar niet, dan het scherm weer gewoon uit laten gaan.
        if (now - liveAt > GIVE_UP_MS) window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    companion object {
        private const val TAG = "BabywatchLive"
        private const val STALL_MS = 3_000L
        private const val RECONNECT_MS = 8_000L
        private const val CONNECT_MS = 20_000L
        private const val GIVE_UP_MS = 60_000L
    }
}

/** De indeling van [LiveActivity], los van de speler. Maten zijn die van de wijzerplaat (450 breed). */
class LiveScreen(context: Context) : FrameLayout(context) {
    val video = TextureView(context)
    private val image = ImageView(context).apply { scaleType = ImageView.ScaleType.CENTER_CROP }
    private val scrim = View(context).apply { setBackgroundColor(0x33000000) }
    /** Maakt los beeld en video donkerder zolang het niet live is. */
    private val old = View(context).apply {
        setBackgroundColor(Freshness.SHADE)
        visibility = GONE
    }
    private val status = TextView(context)
    private val message = TextView(context)
    val listen = sideButton(R.drawable.ic_volume_off, "Geluid aan, ook met het scherm uit")
    val more = sideButton(R.drawable.ic_more, "Verbinding en instellingen")
    private val buttons = SmartButtonView.ORDER.associateWith { b ->
        SmartButtonView(context, b).apply { setOnClickListener { onTap(b) } }
    }
    var onTap: (uniffi.babywatch_core.WatchButton) -> Unit = {}

    /** Wanneer het beeld dat nu te zien is gemaakt is (0 = geen beeld). */
    private var shownAt = 0L
    private var hadLive = false

    init {
        setBackgroundColor(Color.BLACK)
        for (v in listOf(status, message)) {
            v.setTextColor(Color.WHITE)
            v.gravity = Gravity.CENTER
            v.includeFontPadding = false
        }
        for (v in listOf(video, image, scrim, old, status, message, listen, more)) addView(v)
        buttons.values.forEach { addView(it) }
        place()
        message.visibility = GONE
        status.visibility = GONE
    }

    private fun sideButton(icon: Int, label: String) = ImageView(context).apply {
        setImageResource(icon)
        contentDescription = label
        background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(0x99000000.toInt())
        }
    }

    /** Plaatst alles op het scherm; x en y zijn het midden, zoals op de wijzerplaat van 450 breed. */
    private fun place() {
        val w = resources.displayMetrics.widthPixels
        val h = resources.displayMetrics.heightPixels
        val u = minOf(w, h) / 450f
        fun at(v: View, cx: Float, cy: Float, size: Float) {
            v.layoutParams = LayoutParams((size * u).toInt(), (size * u).toInt()).apply {
                leftMargin = (w / 2 + (cx - 225 - size / 2) * u).toInt()
                topMargin = (h / 2 + (cy - 225 - size / 2) * u).toInt()
            }
        }
        SmartButtonView.ORDER.forEachIndexed { i, b -> at(buttons.getValue(b), 107f + i * 118f, 328f, 112f) }
        at(listen, 52f, 205f, 72f)
        at(more, 398f, 205f, 72f)
        for (v in listOf(listen, more)) (18 * u).toInt().let { v.setPadding(it, it, it, it) }
        status.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, 23 * u)
        status.setPadding((16 * u).toInt(), (7 * u).toInt(), (16 * u).toInt(), (7 * u).toInt())
        status.background = GradientDrawable().apply {
            cornerRadius = 30 * u
            setColor(0xA6000000.toInt())
        }
        status.layoutParams = LayoutParams(-2, -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = (26 * u).toInt()
        }
        message.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, 25 * u)
        message.layoutParams = LayoutParams((250 * u).toInt(), -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = (150 * u).toInt()
        }
    }

    fun faces(faces: List<uniffi.babywatch_core.WatchFace>) {
        for ((b, v) in buttons) v.face = faces.firstOrNull { it.button == b } ?: v.face
    }

    /** Dezelfde iconen als de telefoon: wat er nu is, niet wat een tik doet. */
    fun sound(on: Boolean) {
        listen.setImageResource(if (on) R.drawable.ic_volume_up else R.drawable.ic_volume_off)
        listen.contentDescription = if (on) "Geluid uit" else "Geluid aan, ook met het scherm uit"
    }

    /** Een los beeld, tot de stream er is. */
    fun still(bmp: android.graphics.Bitmap, at: Long) {
        if (hadLive) return
        shownAt = at
        image.setImageBitmap(bmp)
    }

    /** Er komen beelden binnen. */
    fun live() {
        hadLive = true
        shownAt = System.currentTimeMillis()
        image.visibility = GONE
        message.visibility = GONE
        old.visibility = GONE
        say(Freshness.LIVE, "Live", null)
    }

    /** Nog geen, of geen nieuwe beelden meer. */
    fun waiting(error: String?) {
        val age = shownAt.takeIf { it > 0 }?.let { "beeld ${Freshness.age(it)}" }
        old.visibility = if (shownAt > 0) VISIBLE else GONE
        when {
            error != null -> say(Freshness.FAILED, "Geen verbinding", age)
            hadLive -> say(Freshness.LOADING, "Beeld hapert", age)
            else -> say(Freshness.LOADING, "Live laden…", age)
        }
        message.text = error
        message.visibility = if (shownAt == 0L && error != null) VISIBLE else GONE
    }

    fun noCamera() {
        status.visibility = GONE
        message.text = "Nog geen camera gekoppeld"
        message.visibility = VISIBLE
    }

    private fun say(color: Int, text: String, detail: String?) {
        status.visibility = VISIBLE
        val s = android.text.SpannableStringBuilder("● ").apply {
            setSpan(android.text.style.ForegroundColorSpan(color), 0, 1, 0)
            val from = length
            append(text)
            setSpan(android.text.style.StyleSpan(android.graphics.Typeface.BOLD), from, length, 0)
            if (detail != null) append("\n").append(detail)
        }
        if (status.text.toString() != s.toString()) status.text = s
    }

    /** Toont dezelfde vierkante uitsnede als de wijzerplaat, schermvullend. */
    fun zoom(width: Int, height: Int, crop: FloatArray) {
        val w = width.toFloat()
        val h = height.toFloat()
        val s = video.width.toFloat()
        if (w <= 0 || h <= 0 || s <= 0) return
        val (fx, fy, fw, fh) = crop.toList()
        val side = maxOf(fw * w, fh * h).coerceAtMost(minOf(w, h))
        val left = ((fx + fw / 2) * w - side / 2).coerceIn(0f, w - side)
        val top = ((fy + fh / 2) * h - side / 2).coerceIn(0f, h - side)
        video.setTransform(Matrix().apply {
            setScale(w / side, h / side)
            postTranslate(-left * s / side, -top * s / side)
        })
    }
}
