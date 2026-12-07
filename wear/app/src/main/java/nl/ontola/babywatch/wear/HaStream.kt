package nl.ontola.babywatch.wear

import android.util.Log
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/** Vraagt Home Assistant om een HLS-adres voor de camera (beeld en geluid). */
object HaStream {
    private val http by lazy { OkHttpClient.Builder().connectTimeout(5, TimeUnit.SECONDS).build() }

    /**
     * Roept [done] één keer aan, op een achtergronddraad: met het volledige
     * adres, of met null en een foutmelding. Geeft de websocket terug om af
     * te breken.
     */
    fun request(store: ConfigStore, done: (url: String?, error: String?) -> Unit): WebSocket {
        val base = store.haUrl!!.trimEnd('/')
        val ws = base.replaceFirst(Regex("^http"), "ws") + "/api/websocket"
        return http.newWebSocket(Request.Builder().url(ws).build(), object : WebSocketListener() {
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
                    "auth_invalid" -> {
                        webSocket.close(1000, null)
                        done(null, "Home Assistant weigert de toegang")
                    }
                    "result" -> {
                        val url = m.optJSONObject("result")?.optString("url").orEmpty()
                        webSocket.close(1000, null)
                        if (m.optBoolean("success") && url.isNotEmpty()) {
                            done(base + url, null)
                        } else {
                            done(null, "Geen stream: ${m.optJSONObject("error")?.optString("message") ?: "onbekend"}")
                        }
                    }
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                Log.w("BabywatchLive", "stream aanvragen mislukt", t)
                done(null, "Camera niet bereikbaar. Zit het horloge op de wifi thuis?")
            }
        })
    }
}
