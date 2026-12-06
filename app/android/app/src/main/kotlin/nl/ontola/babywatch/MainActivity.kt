package nl.ontola.babywatch

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Vanuit recente apps geeft Android de oude widget-tik opnieuw mee:
        // die mag niet nog een keer loggen.
        val fromHistory = intent.flags and android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if ((fromHistory || savedInstanceState != null) && intent.data?.host == "press") {
            intent = android.content.Intent(this, MainActivity::class.java)
        }
        super.onCreate(savedInstanceState)
        // Met een camera erbij mag Babywatch melden dat de baby huilt.
        val camera = getSharedPreferences("babywatch_camera", MODE_PRIVATE).getString("camera", "").orEmpty()
        if (android.os.Build.VERSION.SDK_INT >= 33 && camera.isNotEmpty() &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    override fun onResume() {
        super.onResume()
        current = this
    }

    override fun onPause() {
        if (current === this) current = null
        super.onPause()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == MIC) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED
            micCallbacks.toList().forEach { it(granted) }
            micCallbacks.clear()
        }
    }

    companion object {
        private const val MIC = 7
        private var current: MainActivity? = null
        private val micCallbacks = mutableListOf<(Boolean) -> Unit>()

        /** Vraagt toegang tot de microfoon; false zonder zichtbaar scherm. */
        fun requestMic(done: (Boolean) -> Unit) {
            val a = current
            if (a == null) {
                done(false)
                return
            }
            if (a.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                done(true)
                return
            }
            micCallbacks += done
            if (micCallbacks.size == 1) {
                val perms = mutableListOf(android.Manifest.permission.RECORD_AUDIO)
                if (android.os.Build.VERSION.SDK_INT >= 33) perms += android.Manifest.permission.POST_NOTIFICATIONS
                a.requestPermissions(perms.toTypedArray(), MIC)
            }
        }
    }

    /** De gedeelde engine: blijft draaien als de app dicht gaat (widget). */
    override fun provideFlutterEngine(context: Context): FlutterEngine = BabyEngine.get(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false
}
