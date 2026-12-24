package nl.ontola.babywatch

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** De platformkanalen van de app: horloge (Data Layer) en homescreenwidget. */
object Channels {
    private val main = Handler(Looper.getMainLooper())

    /** Kanaal naar Dart voor de widget; null tot de engine draait. */
    var widget: MethodChannel? = null
        private set

    /** Kanaal naar Dart voor het horloge; null tot de engine draait. */
    var wear: MethodChannel? = null
        private set

    fun register(engine: FlutterEngine, ctx: Context) {
        val messenger = engine.dartExecutor.binaryMessenger
        // Batterij op "Beperkt"? Dan mag de sync niet op de achtergrond draaien.
        MethodChannel(messenger, "babywatch/battery").setMethodCallHandler { call, result ->
            val app = ctx.applicationContext
            when (call.method) {
                "restricted" -> result.success(
                    android.os.Build.VERSION.SDK_INT >= 28 &&
                        app.getSystemService(android.app.ActivityManager::class.java).isBackgroundRestricted,
                )
                "open" -> {
                    runCatching {
                        app.startActivity(
                            android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                .setData(android.net.Uri.parse("package:${app.packageName}"))
                                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        val wearChannel = MethodChannel(messenger, "babywatch/wear")
        wear = wearChannel
        wearChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Zet de Atomic-koppeling klaar voor het gekoppelde horloge
                // (pad /babywatch/config, zie ConfigListenerService in wear/).
                "sendConfig" -> {
                    val req = PutDataMapRequest.create("/babywatch/config").apply {
                        dataMap.putString("config", call.argument<String>("config") ?: "")
                        dataMap.putString("secret", call.argument<String>("secret") ?: "")
                        dataMap.putLong("birthMs", call.argument<Number>("birthMs")?.toLong() ?: -1L)
                        dataMap.putString("snapUrl", call.argument<String>("snapUrl") ?: "")
                        dataMap.putString("snapAuth", call.argument<String>("snapAuth") ?: "")
                        dataMap.putString("snapPin", call.argument<String>("snapPin") ?: "")
                        dataMap.putString("liveUrl", call.argument<String>("liveUrl") ?: "")
                        dataMap.putString("haUrl", call.argument<String>("haUrl") ?: "")
                        dataMap.putString("haToken", call.argument<String>("haToken") ?: "")
                        dataMap.putString("cameraEntity", call.argument<String>("cameraEntity") ?: "")
                        dataMap.putString("cryEntity", call.argument<String>("cryEntity") ?: "")
                        val crop = call.argument<List<Number>>("crop") ?: listOf(0, 0, 1, 1)
                        dataMap.putFloatArray("crop", crop.map { it.toFloat() }.toFloatArray())
                        dataMap.putLong("sentAt", System.currentTimeMillis())
                    }.asPutDataRequest().setUrgent()
                    Wearable.getDataClient(ctx).putDataItem(req)
                        .addOnSuccessListener { result.success(true) }
                        .addOnFailureListener { result.error("wear", it.message, null) }
                }
                // Nieuwe data: het horloge een seintje geven (pad /babywatch/sync).
                // Het horloge houdt Iroh niet de hele tijd aan (batterij) en
                // synct pas na zo'n seintje. Gaat via Bluetooth, kost bijna niets.
                "nudgeWatch" -> Thread {
                    runCatching {
                        val cap = Tasks.await(
                            Wearable.getCapabilityClient(ctx)
                                .getCapability("babywatch_watch", CapabilityClient.FILTER_REACHABLE)
                        )
                        for (node in cap.nodes) {
                            Wearable.getMessageClient(ctx).sendMessage(node.id, "/babywatch/sync", ByteArray(0))
                        }
                    }.onFailure { android.util.Log.w("Babywatch", "seintje naar horloge mislukt", it) }
                    main.post { result.success(true) }
                }.start()
                // Welke horloges zijn verbonden, en op welke staat Babywatch al?
                "watchStatus" -> Thread {
                    val status = runCatching {
                        val nodes = Tasks.await(Wearable.getNodeClient(ctx).connectedNodes)
                        val cap = Tasks.await(
                            Wearable.getCapabilityClient(ctx)
                                .getCapability("babywatch_watch", CapabilityClient.FILTER_ALL)
                        )
                        // Wat het horloge zelf over de sync meldt (pad /babywatch/watch).
                        val items = Tasks.await(
                            Wearable.getDataClient(ctx).getDataItems(
                                android.net.Uri.parse("wear://*/babywatch/watch"),
                            )
                        )
                        val reports = items.map { item ->
                            val m = com.google.android.gms.wearable.DataMapItem.fromDataItem(item).dataMap
                            mapOf(
                                "nodeId" to (m.getString("nodeId") ?: ""),
                                "live" to m.getBoolean("live"),
                                "lastSyncedAt" to m.getLong("lastSyncedAt"),
                                "error" to (m.getString("error") ?: ""),
                                "at" to m.getLong("at"),
                                "wakes" to m.getBoolean("wakes"),
                            )
                        }
                        items.release()
                        mapOf(
                            "watches" to nodes.map { it.displayName },
                            "installed" to cap.nodes.map { it.displayName },
                            "reports" to reports,
                        )
                    }.getOrElse { mapOf("watches" to emptyList<String>(), "installed" to emptyList<String>()) }
                    main.post { result.success(status) }
                }.start()
                // Camera-instellingen voor de gebeurtenissen (CameraEvents).
                // De app hoort rechtstreeks van de Reolink dat de baby huilt.
                "cry" -> {
                    CameraEvents.cryFromCamera(ctx, call.argument<Boolean>("crying") ?: false)
                    result.success(true)
                }
                "cameraConfig" -> {
                    CameraEvents.configure(
                        ctx,
                        call.argument<String>("snapUrl"),
                        call.argument<String>("snapAuth"),
                        call.argument<String>("snapPin"),
                        call.argument<String>("haUrl"),
                        call.argument<String>("haToken"),
                        call.argument<String>("cameraEntity"),
                        call.argument<String>("cryEntity"),
                        call.argument<List<Number>>("crop"),
                    )
                    result.success(true)
                }
                // Echt gezin geopend: blijf op de achtergrond syncen.
                "keepSyncing" -> {
                    runCatching { SyncService.start(ctx) }
                    result.success(true)
                }
                // De opslag (Rust) reageert niet meer: het proces opnieuw
                // starten. De achtergronddienst komt vanzelf terug
                // (START_STICKY); stond de app open, dan opent hij opnieuw.
                "restartProcess" -> {
                    val reopen = call.argument<Boolean>("reopen") ?: false
                    android.util.Log.w("Babywatch", "opslag reageert niet: proces opnieuw starten (reopen=$reopen)")
                    if (reopen) {
                        val intent = android.content.Intent(ctx, MainActivity::class.java)
                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                        val pi = android.app.PendingIntent.getActivity(
                            ctx, 7, intent,
                            android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_CANCEL_CURRENT,
                        )
                        val am = ctx.getSystemService(android.app.AlarmManager::class.java)
                        runCatching { am.set(android.app.AlarmManager.RTC, System.currentTimeMillis() + 800, pi) }
                    }
                    result.success(true)
                    main.postDelayed({ android.os.Process.killProcess(android.os.Process.myPid()) }, 300)
                }
                "wipeEverything" -> {
                    // Alles van dit toestel weg: store, sleutels, voorkeuren.
                    // Android wist de app-data en stopt het proces zelf.
                    android.util.Log.w("Babywatch", "alles wissen op verzoek van de gebruiker")
                    runCatching { ctx.stopService(android.content.Intent(ctx, SyncService::class.java)) }
                    runCatching { ctx.stopService(android.content.Intent(ctx, MonitorService::class.java)) }
                    result.success(true)
                    main.postDelayed({
                        val am = ctx.getSystemService(android.app.ActivityManager::class.java)
                        am.clearApplicationUserData()
                    }, 300)
                }
                else -> result.notImplemented()
            }
        }
        widget = MethodChannel(messenger, "babywatch/widget").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        BabyWidget.save(ctx, call.arguments as? String ?: "[]")
                        result.success(true)
                    }
                    "ready" -> {
                        dartReady = true
                        result.success(true)
                        main.post { flush(ctx) }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        BabyWidget.render(ctx)
    }

    /** Dart luistert naar tikken (HomeWidget.listen). */
    private var dartReady = false

    /** Tikken die binnenkwamen terwijl Dart nog opstartte. */
    private val pending = mutableListOf<String>()

    /**
     * Een tik op de widget: Dart logt hem stil op de achtergrond, ook als de
     * app dicht is. Draait er nog niets, dan start de engine zonder scherm en
     * volgt de tik zodra Dart luistert.
     */
    fun press(ctx: Context, button: String) {
        val ch = widget
        if (ch == null || !dartReady) {
            pending += button
            BabyEngine.get(ctx)
            return
        }
        ch.invokeMethod("press", button, object : MethodChannel.Result {
            override fun success(r: Any?) {}
            override fun error(code: String, msg: String?, details: Any?) {
                android.util.Log.w("BabywatchWidget", "tik niet gelogd: $msg")
            }
            override fun notImplemented() {
                android.util.Log.w("BabywatchWidget", "tik niet gelogd: geen handler")
            }
        })
    }

    private fun flush(ctx: Context) {
        val todo = pending.toList()
        pending.clear()
        for (b in todo) press(ctx, b)
    }
}
