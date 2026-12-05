package nl.ontola.babywatch.wear

import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.WearableListenerService

/**
 * Ontvangt de koppeling van de telefoon-app (pad `/babywatch/config`):
 * Atomic-configuratie, de agent-secret van deze ouder en de geboortedatum.
 */
class ConfigListenerService : WearableListenerService() {
    override fun onDataChanged(events: DataEventBuffer) {
        for (event in events) {
            if (event.type != DataEvent.TYPE_CHANGED) continue
            if (event.dataItem.uri.path != PATH) continue
            val map = DataMapItem.fromDataItem(event.dataItem).dataMap
            val store = ConfigStore.of(this)
            store.configJson = map.getString("config")
            store.secret = map.getString("secret")
            store.birthMs = map.getLong("birthMs", -1).takeIf { it >= 0 }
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

    companion object {
        const val PATH = "/babywatch/config"
    }
}
