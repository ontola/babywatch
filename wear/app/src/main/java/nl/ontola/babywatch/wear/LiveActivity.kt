package nl.ontola.babywatch.wear

import android.app.Activity
import android.graphics.Color
import android.graphics.Matrix
import android.os.Bundle
import android.util.Log
import android.view.Gravity
import android.view.TextureView
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import okhttp3.WebSocket

/**
 * Live beeld en geluid van de babycamera: RTSP rechtstreeks van de Reolink,
 * of de HLS-stream van Home Assistant. Ingezoomd op
 * dezelfde uitsnede als de watchface. Streamt alleen zolang dit scherm open
 * is; daarna gaat de watchface weer terug naar losse beelden.
 */
class LiveActivity : Activity() {
    private var player: ExoPlayer? = null
    private var socket: WebSocket? = null
    private lateinit var video: TextureView
    private lateinit var status: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        video = TextureView(this)
        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 14f
            gravity = Gravity.CENTER
            text = "Live beeld laden…"
        }
        // Blijven luisteren met het scherm uit: het geluid gaat naar de
        // luisterdienst, dit scherm sluit.
        val d = resources.displayMetrics.density
        val listen = TextView(this).apply {
            text = "Blijf luisteren"
            textSize = 13f
            setTextColor(Color.BLACK)
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            setPadding((14 * d).toInt(), (6 * d).toInt(), (14 * d).toInt(), (6 * d).toInt())
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = 100 * d
                setColor(Color.parseColor("#F5A04A"))
            }
            setOnClickListener {
                ListenService.listen(this@LiveActivity, ListenSource.Camera)
                finish()
            }
        }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(video, FrameLayout.LayoutParams(-1, -1))
            addView(status, FrameLayout.LayoutParams(-1, -1))
            addView(listen, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = (14 * d).toInt()
            })
        })
    }

    override fun onStart() {
        super.onStart()
        Core.visible.incrementAndGet()
        val store = ConfigStore.of(this)
        val live = store.liveUrl
        when {
            live != null -> play(live, store.crop)
            store.hasHa && !store.cameraEntity.isNullOrEmpty() -> requestStream(store)
            else -> status.text = "Geen camera ingesteld"
        }
    }

    override fun onStop() {
        super.onStop()
        Core.visible.decrementAndGet()
        SyncReceiver.send(this, "live dicht", sync = false)
        socket?.cancel()
        socket = null
        player?.release()
        player = null
        // Niet op de achtergrond blijven streamen.
        finish()
    }

    private fun requestStream(store: ConfigStore) {
        socket = HaStream.request(store) { url, error ->
            runOnUiThread { if (url != null) play(url, store.crop) else status.text = error }
        }
    }

    private fun play(url: String, crop: FloatArray) {
        if (isFinishing) return
        Log.i(TAG, "live: ${url.replace(Regex("//[^@/]*@"), "//")}")
        val p = ExoPlayer.Builder(this).build()
        player = p
        p.setVideoTextureView(video)
        // Luistert het horloge al naar de camera: niet dubbel afspelen.
        if (Listening.source == ListenSource.Camera) p.volume = 0f
        p.addListener(object : Player.Listener {
            override fun onVideoSizeChanged(size: VideoSize) = zoom(size, crop)

            override fun onRenderedFirstFrame() {
                status.text = ""
            }

            override fun onPlayerError(error: PlaybackException) {
                Log.w(TAG, "afspelen mislukt", error)
                status.text = "Live beeld haperde"
            }
        })
        p.setMediaItem(MediaItem.fromUri(url))
        p.prepare()
        p.play()
    }

    /** Toont dezelfde vierkante uitsnede als de watchface, schermvullend. */
    private fun zoom(size: VideoSize, crop: FloatArray) {
        val w = size.width.toFloat()
        val h = size.height.toFloat()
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

    companion object {
        private const val TAG = "BabywatchLive"
    }
}
