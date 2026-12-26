package nl.ontola.babywatch

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.lang.ref.WeakReference

/**
 * Het alarm zelf: een scherm over alles heen, ook op het vergrendelscherm,
 * met een grote knop om het te stoppen. Gaat vanzelf dicht als het alarm
 * elders wordt uitgezet.
 */
class AlarmActivity : Activity() {
    companion object {
        const val EXTRA_TEXT = "text"
        const val EXTRA_TITLE = "title"

        /** Ook een knop om het in de app weer aan te zetten ([MonitorGuard]). */
        const val EXTRA_RESUME = "resume"
        private var current: WeakReference<AlarmActivity>? = null

        fun closeAll() {
            current?.get()?.let { if (!it.isFinishing) it.finish() }
            current = null
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = WeakReference(this)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val d = resources.displayMetrics.density
        val text = intent.getStringExtra(EXTRA_TEXT).orEmpty()
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.rgb(0x5A, 0x1A, 0x1A))
            setPadding((32 * d).toInt(), (32 * d).toInt(), (32 * d).toInt(), (32 * d).toInt())
        }
        layout.addView(TextView(this).apply {
            this.text = intent.getStringExtra(EXTRA_TITLE) ?: "Babyfoon niet bereikbaar"
            textSize = 30f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
        })
        layout.addView(TextView(this).apply {
            this.text = text.ifEmpty { "De babyfoon geeft al even geen teken. Ga even kijken." }
            textSize = 18f
            setTextColor(Color.rgb(0xF0, 0xD0, 0xD0))
            gravity = Gravity.CENTER
            setPadding(0, (16 * d).toInt(), 0, (48 * d).toInt())
        })
        if (intent.getBooleanExtra(EXTRA_RESUME, false)) {
            layout.addView(
                Button(this).apply {
                    this.text = "Weer aanzetten"
                    textSize = 24f
                    setTextColor(Color.rgb(0x5A, 0x1A, 0x1A))
                    setBackgroundColor(Color.WHITE)
                    setOnClickListener { resume() }
                },
                LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, (88 * d).toInt())
                    .apply { bottomMargin = (16 * d).toInt() },
            )
        }
        layout.addView(
            Button(this).apply {
                this.text = "Alarm stoppen"
                textSize = 24f
                setTextColor(Color.rgb(0x5A, 0x1A, 0x1A))
                setBackgroundColor(Color.WHITE)
                setOnClickListener { stopAlarm() }
            },
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, (88 * d).toInt()),
        )
        setContentView(layout)
    }

    /** De app opent, zet het geluid of de microfoon weer aan en sluit het alarm. */
    private fun resume() {
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(KeyguardManager::class.java).requestDismissKeyguard(this, null)
        }
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun stopAlarm() {
        AlarmStopReceiver.stop(this)
        finish()
    }

    // Terug-knop stopt ook het alarm: nooit een alarm zonder uitweg.
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        stopAlarm()
    }

    override fun onDestroy() {
        if (current?.get() === this) current = null
        super.onDestroy()
    }
}
