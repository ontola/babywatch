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
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Live beeld en geluid van de babycamera: RTSP rechtstreeks van de Reolink,
 * of de HLS-stream van Home Assistant. Ingezoomd op
 * dezelfde uitsnede als de watchface. Streamt alleen zolang dit scherm open
 * is; daarna gaat de watchface weer terug naar losse beelden.
 */
class LiveActivity : Activity() {
    private val http = OkHttpClient.Builder().connectTimeout(5, TimeUnit.SECONDS).build()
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
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(video, FrameLayout.LayoutParams(-1, -1))
            addView(status, FrameLayout.LayoutParams(-1, -1))
        })
    }

    override fun onStart() {
        super.onStart()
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
        socket?.cancel()
        socket = null
        player?.release()
        player = null
        // Niet op de achtergrond blijven streamen.
        finish()
    }

    /** Vraagt Home Assistant om een HLS-adres voor de camera. */
    private fun requestStream(store: ConfigStore) {
        val base = store.haUrl!!.trimEnd('/')
        val ws = base.replaceFirst(Regex("^http"), "ws") + "/api/websocket"
        socket = http.newWebSocket(Request.Builder().url(ws).build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                val m = JSONObject(text)
                when (m.optString("type")) {
                    "auth_required" -> webSocket.send(
                        JSONObject().put("type", "auth").put("access_token", store.haToken).toString(),
                    )
                    "auth_ok" -> webSocket.send(
                        JSONObject().put("id", 1).put("type", "camera/stream")
                            .put("entity_id", store.cameraEntity).toString(),
                    )
                    "auth_invalid" -> fail("Home Assistant weigert de toegang")
                    "result" -> {
                        val url = m.optJSONObject("result")?.optString("url").orEmpty()
                        webSocket.close(1000, null)
                        if (m.optBoolean("success") && url.isNotEmpty()) {
                            runOnUiThread { play(base + url, store.crop) }
                        } else {
                            fail("Geen stream: ${m.optJSONObject("error")?.optString("message") ?: "onbekend"}")
                        }
                    }
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                Log.w(TAG, "stream aanvragen mislukt", t)
                fail("Camera niet bereikbaar. Zit het horloge op de wifi thuis?")
            }
        })
    }

    private fun fail(msg: String) = runOnUiThread { status.text = msg }

    private fun play(url: String, crop: FloatArray) {
        if (isFinishing) return
        Log.i(TAG, "live: ${url.replace(Regex("//[^@/]*@"), "//")}")
        val p = ExoPlayer.Builder(this).build()
        player = p
        p.setVideoTextureView(video)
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
