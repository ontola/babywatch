package nl.ontola.babywatch

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.Asset
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Luistert via de websocket van Home Assistant naar de sensoren van de
 * babycamera (beweging, persoon, huilen), als dit toestel HA heeft. Het
 * beeld komt van de camera zelf (Reolink) of via HA. Gebeurt er iets, dan haalt de
 * telefoon een paar minuten lang elke 12 seconden een beeld op en stuurt het
 * via Bluetooth (Wear Data Layer) naar het horloge. Huilt de baby, dan trilt
 * het horloge en komt er een melding op de telefoon.
 *
 * Rustig is de standaard: zonder gebeurtenis gaat er niets over de lijn en
 * ververst het horloge zelf elke 5 minuten.
 */
object CameraEvents {
    private const val TAG = "BabywatchEvents"
    private const val PREFS = "babywatch_camera"
    private const val BURST_MS = 3 * 60_000L
    private const val FRAME_EVERY_S = 12L
    private const val CRY_ALERT_GAP_MS = 2 * 60_000L
    private const val SIZE = 320
    const val FRAME_PATH = "/babywatch/frame"
    const val CRY_PATH = "/babywatch/cry"

    private val http = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .pingInterval(30, TimeUnit.SECONDS)
        .build()
    private val worker = Executors.newSingleThreadScheduledExecutor()

    private lateinit var app: Context
    private var socket: WebSocket? = null
    private var generation = 0
    private var burstUntil = 0L
    private var burst: ScheduledFuture<*>? = null
    private var crying = false
    private var lastCryAlert = 0L

    private class Cam(
        val snapUrl: String,
        val snapAuth: String?,
        val snapPin: String?,
        val url: String?,
        val token: String?,
        val camera: String?,
        val cry: String?,
        val crop: FloatArray,
    ) {
        /** `camera.babykamer_fluent` -> `babykamer`; de Reolink-sensoren heten daarnaar. */
        val prefix = camera?.removePrefix("camera.")
            ?.replace(Regex("_(fluent|clear|snapshots_fluent|snapshots_clear|sub|main|ext)$"), "")

        val sensors: List<String>
            get() = listOfNotNull(
                prefix?.let { "binary_sensor.${it}_motion" },
                prefix?.let { "binary_sensor.${it}_person" },
                prefix?.let { "binary_sensor.${it}_baby_crying" },
                cry,
            ).distinct()

        val hasHa get() = !url.isNullOrEmpty() && !token.isNullOrEmpty() && sensors.isNotEmpty()

        fun isCry(entity: String) = entity == cry || entity.endsWith("_baby_crying")
    }

    /** Nieuwe camera-instellingen uit de app; verbindt opnieuw. */
    fun configure(
        ctx: Context,
        snapUrl: String?,
        snapAuth: String?,
        snapPin: String?,
        url: String?,
        token: String?,
        camera: String?,
        cry: String?,
        crop: List<Number>?,
    ) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("snapUrl", snapUrl ?: "")
            .putString("snapAuth", snapAuth ?: "")
            .putString("snapPin", snapPin ?: "")
            .putString("url", url ?: "")
            .putString("token", token ?: "")
            .putString("camera", camera ?: "")
            .putString("cry", cry ?: "")
            .putString("crop", (crop ?: listOf(0, 0, 1, 1)).joinToString(","))
            .apply()
        start(ctx)
    }

    /**
     * Huilen dat de app rechtstreeks van de camera hoort (Reolink, zonder
     * Home Assistant): zelfde melding, trillen en beelden als via HA.
     */
    fun cryFromCamera(ctx: Context, now: Boolean) {
        app = ctx.applicationContext
        worker.execute {
            val was = crying
            crying = now
            val cam = load()
            if (now && !was) alertCry()
            if (cam != null) {
                if (now) startBurst(cam) else sendFrame(cam)
            }
        }
    }

    fun start(ctx: Context) {
        app = ctx.applicationContext
        worker.execute { connect() }
    }

    private fun load(): Cam? {
        val p = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val snapUrl = p.getString("snapUrl", "").orEmpty()
        if (snapUrl.isEmpty()) return null
        val crop = p.getString("crop", "0,0,1,1")!!.split(",").mapNotNull { it.toFloatOrNull() }
            .takeIf { it.size == 4 } ?: listOf(0f, 0f, 1f, 1f)
        return Cam(
            snapUrl,
            p.getString("snapAuth", "")?.ifEmpty { null },
            p.getString("snapPin", "")?.ifEmpty { null },
            p.getString("url", "")?.ifEmpty { null }?.trimEnd('/'),
            p.getString("token", "")?.ifEmpty { null },
            p.getString("camera", "")?.ifEmpty { null },
            p.getString("cry", "")?.ifEmpty { null },
            crop.toFloatArray(),
        )
    }

    // Alles hieronder draait op [worker], één draad: geen locks nodig.

    private fun connect() {
        val gen = ++generation
        socket?.close(1000, null)
        socket = null
        val cam = load() ?: return
        // Zonder Home Assistant op dit toestel: geen gebeurtenissen (nog).
        if (!cam.hasHa) return
        watchNetwork()
        lastConnect = System.currentTimeMillis()
        val wsUrl = cam.url!!.replaceFirst(Regex("^http"), "ws") + "/api/websocket"
        Log.i(TAG, "verbinden met $wsUrl voor ${cam.sensors}")
        socket = http.newWebSocket(Request.Builder().url(wsUrl).build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                worker.execute { if (gen == generation) onHa(webSocket, cam, JSONObject(text)) }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                Log.w(TAG, "websocket weg: ${t.message}")
                retry(gen)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = retry(gen)
        })
    }

    /** Pogingen na elkaar die mislukten; na "auth_ok" weer 0. */
    private var failures = 0
    private var live = false
    private var watchingNetwork = false
    private var lastConnect = 0L

    /**
     * Niet thuis of HA herstart: opnieuw proberen, met een oplopende pauze
     * (1, 2, 4 ... hooguit 10 minuten). Elke minuut proberen hield buitenshuis
     * de mobiele radio wakker. Komt er een (ander) netwerk bij, zoals de wifi
     * thuis, dan meteen opnieuw: zie [watchNetwork].
     */
    private fun retry(gen: Int) {
        worker.execute {
            if (gen != generation) return@execute
            live = false
            failures++
            val wait = minOf(600L, 60L shl minOf(failures - 1, 4))
            worker.schedule({ if (gen == generation) connect() }, wait, TimeUnit.SECONDS)
        }
    }

    private fun watchNetwork() {
        if (watchingNetwork) return
        watchingNetwork = true
        val cm = app.getSystemService(android.net.ConnectivityManager::class.java) ?: return
        runCatching {
            cm.registerDefaultNetworkCallback(object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) {
                    worker.execute {
                        // Het eerste bericht komt meteen bij het aanmelden,
                        // terwijl de eerste poging nog loopt: dat overslaan.
                        val fresh = System.currentTimeMillis() - lastConnect < 10_000
                        if (!live && !fresh && load()?.hasHa == true) {
                            failures = 0
                            connect()
                        }
                    }
                }
            })
        }.onFailure { Log.w(TAG, "netwerk volgen lukt niet: ${it.message}") }
    }

    private fun onHa(ws: WebSocket, cam: Cam, m: JSONObject) {
        when (m.optString("type")) {
            "auth_required" -> ws.send(JSONObject().put("type", "auth").put("access_token", cam.token).toString())
            "auth_ok" -> Log.i(TAG, "verbonden, luistert naar beweging en huilen").also { live = true; failures = 0; ws.send(
                JSONObject()
                    .put("id", 1)
                    .put("type", "subscribe_trigger")
                    .put("trigger", JSONObject().put("platform", "state").put("entity_id", JSONArray(cam.sensors)))
                    .toString(),
            ) }
            "auth_invalid" -> Log.w(TAG, "Home Assistant weigert het token")
            "event" -> {
                val trigger = m.optJSONObject("event")?.optJSONObject("variables")?.optJSONObject("trigger") ?: return
                val entity = trigger.optString("entity_id")
                val to = trigger.optJSONObject("to_state")?.optString("state")
                val from = trigger.optJSONObject("from_state")?.optString("state")
                if (to == from) return
                Log.i(TAG, "$entity: $from -> $to")
                if (cam.isCry(entity)) {
                    crying = to == "on"
                    if (crying) alertCry()
                }
                if (to == "on") startBurst(cam) else if (cam.isCry(entity)) sendFrame(cam)
            }
        }
    }

    private fun startBurst(cam: Cam) {
        burstUntil = System.currentTimeMillis() + BURST_MS
        if (burst?.isDone == false) return
        burst = worker.scheduleWithFixedDelay({
            if (System.currentTimeMillis() > burstUntil) {
                burst?.cancel(false)
            } else {
                sendFrame(cam)
            }
        }, 0, FRAME_EVERY_S, TimeUnit.SECONDS)
    }

    private fun sendFrame(cam: Cam) {
        // Een beeld is alleen voor het horloge. Haal geen grote JPEG op
        // als niemand hem kan ontvangen. Huilmeldingen werken onafhankelijk.
        val connected = runCatching {
            Tasks.await(Wearable.getNodeClient(app).connectedNodes, 2, TimeUnit.SECONDS).isNotEmpty()
        }.getOrDefault(false)
        if (!connected) return
        val jpeg = runCatching { snapshot(cam) }
            .onFailure { Log.w(TAG, "snapshot mislukt: ${it.message}") }
            .getOrNull() ?: return
        val req = PutDataMapRequest.create(FRAME_PATH).apply {
            dataMap.putAsset("frame", Asset.createFromBytes(jpeg))
            dataMap.putLong("at", System.currentTimeMillis())
            dataMap.putBoolean("crying", crying)
        }.asPutDataRequest().setUrgent()
        runCatching { Tasks.await(Wearable.getDataClient(app).putDataItem(req), 10, TimeUnit.SECONDS) }
            .onFailure { Log.w(TAG, "beeld niet naar horloge: ${it.message}") }
    }

    private fun snapshot(cam: Cam): ByteArray? {
        val req = Request.Builder().url(cam.snapUrl).apply {
            cam.snapAuth?.let { header("Authorization", it) }
        }.build()
        // Een Reolink met HTTPS heeft een eigen certificaat: alleen dat ene.
        val client = cam.snapPin?.let { PinnedTls.client(http, it) } ?: http
        val full = client.newCall(req).execute().use { res ->
            if (!res.isSuccessful) return null
            res.body?.byteStream()?.use { BitmapFactory.decodeStream(it) }
        } ?: return null
        var square = cropSquare(full, cam.crop, SIZE)
        if (crying) square = withCryRing(square)
        return ByteArrayOutputStream().also { square.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray()
    }

    /** Een eigen nummer: 1 is de sync, 2 de babyfoon, 3 het alarm. */
    private const val CRY_ID = 4

    private fun alertCry() {
        val now = System.currentTimeMillis()
        if (now - lastCryAlert < CRY_ALERT_GAP_MS) return
        lastCryAlert = now
        // Horloge laten trillen.
        runCatching {
            val nodes = Tasks.await(Wearable.getNodeClient(app).connectedNodes, 5, TimeUnit.SECONDS)
            for (n in nodes) Wearable.getMessageClient(app).sendMessage(n.id, CRY_PATH, ByteArray(0))
        }.onFailure { Log.w(TAG, "horloge niet bereikt: ${it.message}") }
        // Melding op de telefoon zelf (niet doorgestuurd: het horloge trilt al).
        val nm = app.getSystemService(NotificationManager::class.java)
        if (!nm.areNotificationsEnabled()) return
        nm.createNotificationChannel(
            NotificationChannel("huilen", "Baby huilt", NotificationManager.IMPORTANCE_HIGH),
        )
        val open = PendingIntent.getActivity(
            app, 1, Intent(app, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        nm.notify(
            CRY_ID,
            Notification.Builder(app, "huilen")
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle("De baby huilt")
                .setContentText("Gemeld door de babycamera")
                .setContentIntent(open)
                .setAutoCancel(true)
                .setLocalOnly(true)
                .build(),
        )
    }

    private fun withCryRing(src: Bitmap): Bitmap {
        val out = src.copy(Bitmap.Config.ARGB_8888, true)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 18f
            color = Color.parseColor("#FFFF5A5A")
        }
        Canvas(out).drawCircle(SIZE / 2f, SIZE / 2f, SIZE / 2f - 9f, paint)
        return out
    }

    /** Zelfde uitsnede als op het horloge: vierkant rond het midden van de crop. */
    private fun cropSquare(src: Bitmap, crop: FloatArray, size: Int): Bitmap {
        val (fx, fy, fw, fh) = crop.toList()
        val cx = (fx + fw / 2) * src.width
        val cy = (fy + fh / 2) * src.height
        val side = maxOf(fw * src.width, fh * src.height)
            .coerceAtMost(minOf(src.width, src.height).toFloat())
        val left = (cx - side / 2).coerceIn(0f, src.width - side).toInt()
        val top = (cy - side / 2).coerceIn(0f, src.height - side).toInt()
        val square = Bitmap.createBitmap(src, left, top, side.toInt(), side.toInt())
        return Bitmap.createScaledBitmap(square, size, size, true)
    }
}
