package nl.ontola.babywatch.wear

import android.app.Activity
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import uniffi.babywatch_core.WatchButton

/**
 * Eenvoudig app-scherm voor als de watchface niet actief is: dezelfde drie
 * knoppen. Het echte werk gebeurt op de watchface via de complicaties.
 */
class MainActivity : Activity() {
    private val scope: CoroutineScope = MainScope()
    private lateinit var status: TextView
    private val buttons = mutableMapOf<WatchButton, Button>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.BLACK)
            setPadding(24, 24, 24, 24)
        }
        status = TextView(this).apply {
            setTextColor(Color.LTGRAY)
            gravity = Gravity.CENTER
        }
        root.addView(status)
        val colors = mapOf(
            WatchButton.FEED to Color.parseColor("#F5A04A"),
            WatchButton.SLEEP to Color.parseColor("#7AA7FF"),
            WatchButton.DIAPER to Color.parseColor("#4FD1C5"),
        )
        for ((b, c) in colors) {
            val view = Button(this).apply {
                setTextColor(c)
                textSize = 18f
                setOnClickListener { press(b) }
            }
            buttons[b] = view
            root.addView(view)
        }
        setContentView(root)
    }

    override fun onResume() {
        super.onResume()
        refresh()
    }

    private fun refresh() {
        scope.launch {
            val d = withContext(Dispatchers.IO) { Core.dashboard(applicationContext) }
            if (d == null) {
                status.setText(R.string.not_set_up)
                return@launch
            }
            status.text = "Slaap 6u: ${d.sleptLast6hMinutes / 60}u${"%02d".format(d.sleptLast6hMinutes % 60)}"
            for (f in d.faces) {
                buttons[f.button]?.apply {
                    text = f.elapsed
                    contentDescription = f.description
                    setCompoundDrawablesWithIntrinsicBounds(SmartButtonComplication.iconFor(f.icon), 0, 0, 0)
                }
            }
        }
    }

    private fun press(b: WatchButton) {
        scope.launch {
            withContext(Dispatchers.IO) { Core.press(applicationContext, b) }
            SmartButtonComplication.requestUpdateAll(this@MainActivity)
            refresh()
        }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
