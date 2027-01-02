package nl.ontola.babywatch.wear

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Startpunt van de app. Is het horloge gekoppeld, dan opent meteen
 * [LiveActivity]: het camerabeeld met de drie knoppen, zoals de wijzerplaat.
 * Anders, of via de knop met de puntjes daar, toont dit scherm de status:
 * live verbonden met de telefoon of wanneer de laatste sync lukte, en hoe je de wijzerplaat kiest.
 */
class MainActivity : Activity() {
    private val scope: CoroutineScope = MainScope()
    private var ticker: Job? = null
    private lateinit var title: TextView
    private lateinit var detail: TextView
    private lateinit var hint: TextView
    private lateinit var openPhone: TextView
    private lateinit var listen: TextView

    private fun text(sizeSp: Float, color: Int, bold: Boolean = false) = TextView(this).apply {
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        setTextColor(color)
        gravity = Gravity.CENTER
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!intent.getBooleanExtra(EXTRA_STATUS, false) && ConfigStore.of(this).isSetUp) {
            startActivity(android.content.Intent(this, LiveActivity::class.java))
            finish()
            return
        }
        title = text(18f, Color.WHITE, bold = true)
        detail = text(13f, Color.parseColor("#9AA3AF"))
        hint = text(12f, Color.parseColor("#6B7280")).apply {
            text = getString(R.string.pick_face)
        }
        // Telefoon niet bereikbaar: met één tik de app op de telefoon openen.
        openPhone = text(14f, Color.BLACK, bold = true).apply {
            text = getString(R.string.open_on_phone)
            val d = resources.displayMetrics.density
            setPadding((16 * d).toInt(), (8 * d).toInt(), (16 * d).toInt(), (8 * d).toInt())
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = 100 * d
                setColor(Color.parseColor("#F5A04A"))
            }
            visibility = android.view.View.GONE
            setOnClickListener { openOnPhone() }
        }
        // Meeluisteren met een babyfoon of de camera.
        listen = text(14f, Color.BLACK, bold = true).apply {
            text = getString(R.string.listen)
            val d = resources.displayMetrics.density
            setPadding((16 * d).toInt(), (8 * d).toInt(), (16 * d).toInt(), (8 * d).toInt())
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = 100 * d
                setColor(Color.parseColor("#F5A04A"))
            }
            layoutParams = LinearLayout.LayoutParams(-2, -2).apply { bottomMargin = (10 * d).toInt() }
            visibility = android.view.View.GONE
            setOnClickListener {
                startActivity(android.content.Intent(this@MainActivity, ListenActivity::class.java))
            }
        }
        val pad = (resources.displayMetrics.widthPixels * 0.14f).toInt()
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.BLACK)
            setPadding(pad, pad, pad, pad)
            addView(title)
            addView(detail.apply { setPadding(0, 8, 0, 16) })
            addView(listen)
            addView(openPhone)
            addView(hint)
        })
    }

    override fun onResume() {
        super.onResume()
        // Open app: Iroh aan en live houden tot de app weer dicht gaat.
        Core.visible.incrementAndGet()
        SyncReceiver.ifStale(this, "app open", 30_000L)
        ticker = scope.launch {
            while (isActive) {
                refresh()
                delay(5_000)
            }
        }
    }

    override fun onPause() {
        ticker?.cancel()
        Core.visible.decrementAndGet()
        SyncReceiver.send(this, "app dicht", sync = false)
        super.onPause()
    }

    private suspend fun refresh() {
        if (!ConfigStore.of(applicationContext).isSetUp) {
            title.text = getString(R.string.not_linked)
            detail.text = getString(R.string.not_set_up)
            listen.visibility = android.view.View.GONE
            return
        }
        // Start (of hergebruik) de kern; dat houdt ook de sync aan de gang.
        val d = withContext(Dispatchers.IO) { Core.dashboard(applicationContext) }
        listen.visibility = android.view.View.VISIBLE
        val err = Core.lastError
        val live = Core.livePeers() > 0
        // Eén duidelijke status: verbonden, of zoekend met wanneer het laatst lukte.
        title.text = when {
            err != null -> getString(R.string.sync_error)
            live -> getString(R.string.phone_connected)
            else -> getString(R.string.phone_searching)
        }
        openPhone.visibility = if (live || err != null) android.view.View.GONE else android.view.View.VISIBLE
        hint.visibility = if (live) android.view.View.VISIBLE else android.view.View.GONE
        // Niet "gekoppeld", maar wat echt waar is: live, of wanneer de laatste sync lukte.
        val last = Core.lastSyncedAt
        detail.text = when {
            err != null -> err.take(80)
            live -> ""
            else -> listOfNotNull(syncedText(last), Core.dialError?.take(60)).joinToString("\n")
        }
        SmartButtonComplication.requestUpdateAll(this)
    }

    private fun syncedText(last: Long): String = when {
        last <= 0 -> getString(R.string.never_synced)
        System.currentTimeMillis() - last > 24 * 3_600_000L -> getString(
            R.string.last_synced_day,
            java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT, java.text.DateFormat.SHORT).format(java.util.Date(last)),
        )
        else -> getString(R.string.last_synced, java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(java.util.Date(last)))
    }

    private fun openOnPhone() {
        val intent = android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("babywatch://open"))
            .addCategory(android.content.Intent.CATEGORY_BROWSABLE)
        runCatching { androidx.wear.remote.interactions.RemoteActivityHelper(this).startRemoteActivity(intent) }
        // Bevestiging op het horloge, zoals Wear OS dat zelf ook doet.
        android.widget.Toast.makeText(this, R.string.opened_on_phone, android.widget.Toast.LENGTH_SHORT).show()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    companion object {
        /** Toon de status, ook als het horloge gekoppeld is. */
        const val EXTRA_STATUS = "status"
    }
}
