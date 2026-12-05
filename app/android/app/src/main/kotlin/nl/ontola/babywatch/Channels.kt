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

    fun register(engine: FlutterEngine, ctx: Context) {
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "babywatch/wear").setMethodCallHandler { call, result ->
            when (call.method) {
                // Zet de Atomic-koppeling klaar voor het gekoppelde horloge
                // (pad /babywatch/config, zie ConfigListenerService in wear/).
                "sendConfig" -> {
                    val req = PutDataMapRequest.create("/babywatch/config").apply {
                        dataMap.putString("config", call.argument<String>("config") ?: "")
                        dataMap.putString("secret", call.argument<String>("secret") ?: "")
                        dataMap.putLong("birthMs", call.argument<Number>("birthMs")?.toLong() ?: -1L)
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
                // Welke horloges zijn verbonden, en op welke staat Babywatch al?
                "watchStatus" -> Thread {
                    val status = runCatching {
                        val nodes = Tasks.await(Wearable.getNodeClient(ctx).connectedNodes)
                        val cap = Tasks.await(
                            Wearable.getCapabilityClient(ctx)
                                .getCapability("babywatch_watch", CapabilityClient.FILTER_ALL)
                        )
                        mapOf(
                            "watches" to nodes.map { it.displayName },
                            "installed" to cap.nodes.map { it.displayName },
                        )
                    }.getOrElse { mapOf("watches" to emptyList<String>(), "installed" to emptyList<String>()) }
                    main.post { result.success(status) }
                }.start()
                // Echt gezin geopend: blijf op de achtergrond syncen.
                "keepSyncing" -> {
                    runCatching { SyncService.start(ctx) }
                    result.success(true)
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
                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * Een tik op de widget naar Dart. Net na een koude start luistert Dart nog
     * niet; probeer het dan even opnieuw.
     */
    fun press(ctx: Context, button: String, attempt: Int = 0) {
        BabyApp.engine(ctx)
        val ch = widget ?: return
        ch.invokeMethod("press", button, object : MethodChannel.Result {
            override fun success(r: Any?) {}
            override fun error(code: String, msg: String?, details: Any?) {}
            override fun notImplemented() {
                if (attempt < 30) main.postDelayed({ press(ctx, button, attempt + 1) }, 500)
            }
        })
    }
}
