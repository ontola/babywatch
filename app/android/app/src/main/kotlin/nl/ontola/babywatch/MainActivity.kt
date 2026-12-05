package nl.ontola.babywatch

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
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Channels.register(flutterEngine, applicationContext)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        Channels.unregister(applicationContext)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
