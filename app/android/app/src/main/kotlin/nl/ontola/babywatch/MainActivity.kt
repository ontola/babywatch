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

    /** De gedeelde engine: blijft draaien als de app dicht gaat (widget). */
    override fun provideFlutterEngine(context: Context): FlutterEngine = BabyEngine.get(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false
}
