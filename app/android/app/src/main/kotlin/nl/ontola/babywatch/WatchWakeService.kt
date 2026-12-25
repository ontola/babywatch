package nl.ontola.babywatch

import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * Het horloge wil syncen (pad /babywatch/wake). Heeft Android de app gestopt,
 * dan start Google Play-services hem hiervoor weer, en is de telefoon binnen
 * een paar tellen bereikbaar. Draait alles al, dan gebeurt er niets.
 */
class WatchWakeService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        if (event.path == PATH) KeepAlive.ensure(applicationContext, "horloge")
    }

    companion object {
        const val PATH = "/babywatch/wake"
    }
}
