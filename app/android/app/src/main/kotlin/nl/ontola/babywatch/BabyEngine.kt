package nl.ontola.babywatch

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Eén Flutter-engine voor het hele proces, los van het scherm. De app-activity
 * gebruikt hem, maar hij blijft draaien als je de app sluit, zodat een tik op
 * de widget stil op de achtergrond logt. Draait het proces niet, dan start een
 * tik hem zonder scherm.
 */
object BabyEngine {
    private const val ID = "babywatch"

    val running get() = FlutterEngineCache.getInstance().get(ID) != null

    /** Moet op de main thread. */
    fun get(context: Context): FlutterEngine {
        FlutterEngineCache.getInstance().get(ID)?.let { return it }
        val ctx = context.applicationContext
        val engine = FlutterEngine(ctx)
        Channels.register(engine, ctx)
        Monitor.register(engine, ctx)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ID, engine)
        return engine
    }
}
