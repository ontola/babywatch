package nl.ontola.babywatch.wear

import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Meeluisteren kiezen: een babyfoon van het gezin of het geluid van de
 * camera. Het geluid loopt door met het scherm uit ([ListenService]); dit
 * scherm toont de toestand, en Stop en Alarm uit zijn altijd te bereiken.
 */
class ListenActivity : Activity() {
    private val scope = MainScope()
    private lateinit var status: TextView
    private lateinit var alarmOff: TextView
    private lateinit var stop: TextView
    private lateinit var sources: LinearLayout
    private lateinit var hint: TextView
    private val onChange: () -> Unit = { render() }

    private val density get() = resources.displayMetrics.density

    private fun text(sizeSp: Float, color: Int, bold: Boolean = false) = TextView(this).apply {
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        setTextColor(color)
        gravity = Gravity.CENTER
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun pill(label: String, bg: Int, fg: Int = Color.BLACK, onClick: () -> Unit) =
        text(15f, fg, bold = true).apply {
            text = label
            val d = density
            setPadding((16 * d).toInt(), (10 * d).toInt(), (16 * d).toInt(), (10 * d).toInt())
            background = GradientDrawable().apply {
                cornerRadius = 100 * d
                setColor(bg)
            }
            layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = (6 * d).toInt() }
            setOnClickListener { onClick() }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // De draaiknop en volumeknoppen regelen het geluid van het meeluisteren.
        volumeControlStream = AudioManager.STREAM_MUSIC
        status = text(15f, Color.WHITE, bold = true)
        alarmOff = pill("Alarm uit", Color.parseColor("#EF4444"), Color.WHITE) {
            ListenService.alarmOff(this)
        }
        stop = pill("Stop", Color.parseColor("#374151"), Color.WHITE) {
            ListenService.stop(this)
        }
        sources = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        hint = text(12f, Color.parseColor("#9AA3AF")).apply {
            text = "Zoeken…"
            setPadding(0, (8 * density).toInt(), 0, 0)
        }
        val pad = (resources.displayMetrics.widthPixels * 0.14f).toInt()
        setContentView(ScrollView(this).apply {
            setBackgroundColor(Color.BLACK)
            isFillViewport = true
            addView(LinearLayout(this@ListenActivity).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(pad, pad, pad, pad)
                addView(text(13f, Color.parseColor("#9AA3AF")).apply { text = "Meeluisteren" })
                addView(status.apply { setPadding(0, (4 * density).toInt(), 0, (4 * density).toInt()) })
                addView(alarmOff)
                addView(stop)
                addView(sources)
                addView(hint)
            })
        })
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    override fun onResume() {
        super.onResume()
        Core.visible.incrementAndGet()
        Listening.watch(onChange)
        render()
        loadSources()
    }

    override fun onPause() {
        Core.visible.decrementAndGet()
        SyncReceiver.send(this, "luisteren dicht", sync = false)
        Listening.unwatch(onChange)
        super.onPause()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun render() {
        val active = Listening.source != null
        status.text = if (active) Listening.label() else ""
        status.visibility = if (active) View.VISIBLE else View.GONE
        status.setTextColor(
            when {
                Listening.alarm || Listening.phase == ListenPhase.Lost -> Color.parseColor("#EF4444")
                Listening.sound == "crying" -> Color.parseColor("#F5A04A")
                else -> Color.WHITE
            },
        )
        alarmOff.visibility = if (Listening.alarm) View.VISIBLE else View.GONE
        stop.visibility = if (active) View.VISIBLE else View.GONE
    }

    private fun loadSources() = scope.launch {
        val monitors = withContext(Dispatchers.IO) { Core.activeMonitors(applicationContext) }
        val store = withContext(Dispatchers.IO) { ConfigStore.of(applicationContext) }
        val camera = store.liveUrl != null || (store.hasHa && !store.cameraEntity.isNullOrEmpty())
        sources.removeAllViews()
        val orange = Color.parseColor("#F5A04A")
        for (m in monitors) {
            sources.addView(pill(m.name, orange) { start(ListenSource.Monitor(m.node, m.name)) })
        }
        if (camera) sources.addView(pill(getString(R.string.camera), orange) { start(ListenSource.Camera) })
        hint.text = if (monitors.isEmpty() && !camera) {
            "Zet een telefoon in babyfoonstand of koppel een camera in de app."
        } else {
            "Het geluid loopt door met het scherm uit."
        }
    }

    private fun start(src: ListenSource) {
        ListenService.listen(this, src)
        render()
    }
}
