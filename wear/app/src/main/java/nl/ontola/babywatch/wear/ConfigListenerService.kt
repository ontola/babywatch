package nl.ontola.babywatch.wear

import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableListenerService
import java.util.concurrent.TimeUnit

/**
 * Ontvangt de koppeling van de telefoon-app (pad `/babywatch/config`):
 * Atomic-configuratie, de agent-secret van deze ouder en de geboortedatum.
 * Bij beweging of huilen stuurt de telefoon ook verse camerabeelden
 * (`/babywatch/frame`) en een tril-signaal (`/babywatch/cry`).
 */
class ConfigListenerService : WearableListenerService() {
    override fun onDataChanged(events: DataEventBuffer) {
        for (event in events) {
            if (event.type != DataEvent.TYPE_CHANGED) continue
            if (event.dataItem.uri.path == FRAME_PATH) {
                saveFrame(DataMapItem.fromDataItem(event.dataItem).dataMap)
                continue
            }
            if (event.dataItem.uri.path != PATH) continue
            val map = DataMapItem.fromDataItem(event.dataItem).dataMap
            val store = ConfigStore.of(this)
            store.configJson = map.getString("config")
            store.secret = map.getString("secret")
            store.birthMs = map.getLong("birthMs", -1).takeIf { it >= 0 }
            store.snapUrl = map.getString("snapUrl")
            store.snapAuth = map.getString("snapAuth")
            store.snapPin = map.getString("snapPin")
            store.liveUrl = map.getString("liveUrl")
            store.haUrl = map.getString("haUrl")
            store.haToken = map.getString("haToken")
            store.cameraEntity = map.getString("cameraEntity")
            store.cryEntity = map.getString("cryEntity")
            map.getFloatArray("crop")?.takeIf { it.size == 4 }?.let { store.crop = it }
            Core.reset()
            SmartButtonComplication.requestUpdateAll(this)
            CameraComplicationService.requestUpdate(this)
        }
    }

    private fun saveFrame(map: com.google.android.gms.wearable.DataMap) {
        val asset = map.getAsset("frame") ?: return
        val at = map.getLong("at")
        runCatching {
            val fd = Tasks.await(Wearable.getDataClient(this).getFdForAsset(asset), 10, TimeUnit.SECONDS)
            val bytes = fd.inputStream.use { it.readBytes() }
            CameraComplicationService.savePushed(this, bytes, at)
            CameraComplicationService.requestUpdate(this)
        }.onFailure { android.util.Log.w("BabywatchCamera", "beeld van telefoon mislukt", it) }
    }

    override fun onMessageReceived(event: MessageEvent) {
        if (event.path != CRY_PATH) return
        Buzz.cry(this)
        CameraComplicationService.requestUpdate(this)
    }

    companion object {
        const val PATH = "/babywatch/config"
        const val FRAME_PATH = "/babywatch/frame"
        const val CRY_PATH = "/babywatch/cry"
    }
}
