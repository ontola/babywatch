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
 * De watchface is het echte scherm. Deze app draait de sync op de achtergrond
 * en levert de complicaties; het eigen scherm is alleen een status: gekoppeld,
 * verbonden met de telefoon, en hoe je de wijzerplaat kiest.
 */
class MainActivity : Activity() {
    private val scope: CoroutineScope = MainScope()
    private var ticker: Job? = null
    private lateinit var title: TextView
    private lateinit var detail: TextView
    private lateinit var hint: TextView

    private fun text(sizeSp: Float, color: Int, bold: Boolean = false) = TextView(this).apply {
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        setTextColor(color)
        gravity = Gravity.CENTER
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        title = text(18f, Color.WHITE, bold = true)
        detail = text(13f, Color.parseColor("#9AA3AF"))
        hint = text(12f, Color.parseColor("#6B7280")).apply {
            text = getString(R.string.pick_face)
        }
        val pad = (resources.displayMetrics.widthPixels * 0.14f).toInt()
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.BLACK)
            setPadding(pad, pad, pad, pad)
            addView(title)
            addView(detail.apply { setPadding(0, 8, 0, 16) })
            addView(hint)
        })
    }

    override fun onResume() {
        super.onResume()
        ticker = scope.launch {
            while (isActive) {
                refresh()
                delay(5_000)
            }
        }
    }

    override fun onPause() {
        ticker?.cancel()
        super.onPause()
    }

    private suspend fun refresh() {
        if (!ConfigStore(applicationContext).isSetUp) {
            title.text = getString(R.string.not_linked)
            detail.text = getString(R.string.not_set_up)
            return
        }
        // Start (of hergebruik) de kern; dat houdt ook de sync aan de gang.
        val d = withContext(Dispatchers.IO) { Core.dashboard(applicationContext) }
        val err = Core.lastError
        title.text = when {
            err != null -> getString(R.string.sync_error)
            Core.livePeers() > 0 -> getString(R.string.phone_connected)
            else -> getString(R.string.phone_searching)
        }
        detail.text = err?.take(80) ?: if (d == null) "" else getString(R.string.synced_ok)
        SmartButtonComplication.requestUpdateAll(this)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
