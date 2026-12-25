package nl.ontola.babywatch

import android.os.Handler
import android.os.Looper
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * Het horloge wil syncen (pad /babywatch/wake). Op de achtergrond kan de
 * telefoon zijn verbinding dicht hebben om batterij te sparen; Dart zet hem dan
 * even open. Draaide de app niet, dan start hij hier, met de verbinding open.
 */
class WatchWakeService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        if (event.path != PATH) return
        Handler(Looper.getMainLooper()).post {
            runCatching {
                BabyEngine.get(applicationContext)
                Channels.wear?.invokeMethod("wake", null)
            }.onFailure { android.util.Log.w("Babywatch", "wekken door horloge mislukt", it) }
        }
    }

    companion object {
        const val PATH = "/babywatch/wake"
    }
}
