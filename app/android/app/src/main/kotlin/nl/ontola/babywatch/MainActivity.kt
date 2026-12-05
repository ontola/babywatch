package nl.ontola.babywatch

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Toont de gedeelde engine uit [BabyApp]; die leeft door als het scherm dicht gaat. */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = BabyApp.engine(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false
}
