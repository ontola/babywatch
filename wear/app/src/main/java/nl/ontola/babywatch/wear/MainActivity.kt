package nl.ontola.babywatch.wear

import android.app.Activity
import android.os.Bundle
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import uniffi.babywatch_core.WatchButton

/**
 * App-scherm voor als de watchface niet actief is: dezelfde tijd en drie ronde
 * slimme knoppen als watchface C2. Het echte werk gebeurt op de watchface.
 */
class MainActivity : Activity() {
    private val scope: CoroutineScope = MainScope()
    private lateinit var face: BabyFaceView
    private var ticker: Job? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        face = BabyFaceView(this).apply { onPress = ::press }
        setContentView(face)
    }

    override fun onResume() {
        super.onResume()
        ticker = scope.launch {
            while (isActive) {
                refresh()
                delay(if (face.dashboard == null) 5_000 else 20_000)
            }
        }
    }

    override fun onPause() {
        ticker?.cancel()
        super.onPause()
    }

    private suspend fun refresh() {
        if (!ConfigStore(applicationContext).isSetUp) {
            face.dashboard = null
            face.message = getString(R.string.not_set_up)
            return
        }
        val d = withContext(Dispatchers.IO) { Core.dashboard(applicationContext) }
        face.message = if (d == null) getString(R.string.no_data) else null
        face.dashboard = d
        face.status = Core.lastError?.let { "fout: ${it.take(40)}" }
            ?: if (Core.livePeers() > 0) getString(R.string.phone_connected) else getString(R.string.phone_searching)
        face.camera = withContext(Dispatchers.IO) { CameraComplicationService.snapshot(applicationContext) } ?: face.camera
    }

    private fun press(b: WatchButton) {
        scope.launch {
            withContext(Dispatchers.IO) { Core.press(applicationContext, b) }
            SmartButtonComplication.requestUpdateAll(this@MainActivity)
            refresh()
        }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
