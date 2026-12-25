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
    /** Het vangnet van oudere versies, dat elk kwartier keek. */
    private const val OLD_JOB = 41
    /** Twee taken om en om: een taak die zichzelf opnieuw plant, breekt zich af. */
    private const val JOB_A = 42
    private const val JOB_B = 43
    private const val EVERY_MS = 5 * 60_000L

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

    /**
     * Vangnet: elke vijf minuten kijken of alles nog draait. Een vaste taak
     * mag van Android hooguit elk kwartier, en zo lang mag een huilmelding
     * niet wegblijven. Slaapt de telefoon, dan stelt Android hem uit.
     */
    fun schedule(context: Context) {
        val js = context.getSystemService(JobScheduler::class.java)
        js.cancel(OLD_JOB)
        if (js.getPendingJob(JOB_A) == null && js.getPendingJob(JOB_B) == null) plan(context, JOB_A)
    }

    /** De volgende controle klaarzetten, voordat deze iets doet. */
    fun next(context: Context, now: Int) = plan(context, if (now == JOB_A) JOB_B else JOB_A)

    private fun plan(context: Context, id: Int) {
        context.getSystemService(JobScheduler::class.java).schedule(
            JobInfo.Builder(id, ComponentName(context, KeepAliveJob::class.java))
                .setMinimumLatency(EVERY_MS)
                .setPersisted(true)
                .build(),
        )
    }
}

class KeepAliveJob : JobService() {
    private val main = Handler(Looper.getMainLooper())

    override fun onStartJob(params: JobParameters): Boolean {
        if (!KeepAlive.configured(applicationContext)) return false
        KeepAlive.next(applicationContext, params.jobId)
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
