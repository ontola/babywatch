package nl.ontola.babywatch

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log

/**
 * Zet Babywatch weer aan als de telefoon hem gestopt heeft (geheugen, of een
 * fabrikant die apps op de achtergrond sluit), zonder dat iemand daarvoor
 * instellingen hoeft te veranderen.
 */
object KeepAlive {
    private const val TAG = "BabywatchStartup"
    private const val JOB = 41
    private const val EVERY_MS = 15 * 60_000L

    /** Zit dit toestel in een gezin? Anders valt er niets te draaien. */
    fun configured(context: Context): Boolean =
        !context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.atomicConfig", null).isNullOrEmpty()

    /**
     * Node en sync-dienst starten als ze niet draaien. Geeft terug of de node
     * of de dienst nog gestart moest worden.
     */
    fun ensure(context: Context, why: String): Boolean {
        if (!configured(context) || (BabyEngine.running && SyncService.running)) return false
        Log.i(TAG, "node of dienst draait niet, starten ($why)")
        Handler(Looper.getMainLooper()).post {
            runCatching { BabyEngine.get(context) }.onFailure { Log.w(TAG, "engine starten mislukt", it) }
            // Vanaf de achtergrond mag dit niet altijd. De node draait dan wel,
            // maar zonder de dienst kan Android het proces eerder stoppen.
            runCatching { SyncService.start(context) }.onFailure {
                Log.w(TAG, "sync-dienst starten mislukt", it)
                CameraEvents.start(context)
            }
        }
        return true
    }

    /** Vangnet: elk kwartier kijken of alles nog draait. Kost niets als dat zo is. */
    fun schedule(context: Context) {
        val js = context.getSystemService(JobScheduler::class.java)
        if (js.getPendingJob(JOB) != null) return
        js.schedule(
            JobInfo.Builder(JOB, ComponentName(context, KeepAliveJob::class.java))
                .setPeriodic(EVERY_MS)
                .setPersisted(true)
                .build(),
        )
    }
}

class KeepAliveJob : JobService() {
    private val main = Handler(Looper.getMainLooper())

    override fun onStartJob(params: JobParameters): Boolean {
        if (!KeepAlive.ensure(applicationContext, "vangnet")) return false
        // De job even openhouden: zo lang mag het proces zeker blijven draaien
        // en kan de node syncen, ook als de dienst niet mocht starten.
        main.postDelayed({ jobFinished(params, false) }, 60_000)
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        main.removeCallbacksAndMessages(null)
        return false
    }
}
