package nl.ontola.babywatch

import io.flutter.app.FlutterApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Eén Flutter-engine voor het hele proces, los van het scherm. Zo kan de
 * homescreenwidget loggen zonder dat de app opent, en blijft de sync in de
 * Dart-kant draaien zolang de SyncService het proces in leven houdt.
 */
class BabyApp : FlutterApplication() {
    override fun onCreate() {
        super.onCreate()
        engine(this)
    }

    companion object {
        const val ENGINE = "main"

        fun engine(app: android.content.Context): FlutterEngine {
            FlutterEngineCache.getInstance().get(ENGINE)?.let { return it }
            val ctx = app.applicationContext
            val engine = FlutterEngine(ctx)
            Channels.register(engine, ctx)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            FlutterEngineCache.getInstance().put(ENGINE, engine)
            return engine
        }
    }
}
