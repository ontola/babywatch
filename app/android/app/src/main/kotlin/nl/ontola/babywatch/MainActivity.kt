package nl.ontola.babywatch

import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "babywatch/wear")
            .setMethodCallHandler { call, result ->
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
                            val crop = call.argument<List<Number>>("crop") ?: listOf(0, 0, 1, 1)
                            dataMap.putFloatArray("crop", crop.map { it.toFloat() }.toFloatArray())
                            dataMap.putLong("sentAt", System.currentTimeMillis())
                        }.asPutDataRequest().setUrgent()
                        Wearable.getDataClient(this).putDataItem(req)
                            .addOnSuccessListener { result.success(true) }
                            .addOnFailureListener { result.error("wear", it.message, null) }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
