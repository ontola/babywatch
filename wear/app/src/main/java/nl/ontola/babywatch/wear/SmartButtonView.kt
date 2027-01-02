package nl.ontola.babywatch.wear

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.view.View
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchFace

/** Dezelfde ronde knop als op de wijzerplaat: icoon, tijd en een ring voor de behoefte. */
class SmartButtonView(context: Context, private val button: WatchButton) : View(context) {
    private val color = COLORS.getValue(button)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    var face: WatchFace? = null
        set(v) {
            field = v
            contentDescription = "${label(button)}, ${elapsed(v?.sinceMs)}"
            invalidate()
        }

    init {
        isClickable = true
        contentDescription = label(button)
    }

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        // Meteen te zien dat je raakt.
        scaleX = if (isPressed) 0.92f else 1f
        scaleY = scaleX
    }

    override fun onDraw(canvas: Canvas) {
        val s = width.toFloat()
        val score = (face?.needScore ?: 0.0).coerceIn(0.0, 1.0)
        val full = score >= 1.0
        paint.style = Paint.Style.FILL
        paint.color = if (full) color else dark(color)
        canvas.drawCircle(s / 2, s / 2, s / 2, paint)
        if (!full) {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = s * 0.05f
            paint.strokeCap = Paint.Cap.ROUND
            val m = s * 0.03f
            paint.color = (color and 0x00FFFFFF) or 0x40000000
            canvas.drawArc(m, m, s - m, s - m, 0f, 360f, false, paint)
            paint.color = color
            if (score > 0) canvas.drawArc(m, m, s - m, s - m, -90f, (score * 360).toFloat(), false, paint)
        }
        val fg = if (full) 0xFF111111.toInt() else color
        context.getDrawable(SmartButtonComplication.iconFor(face?.icon ?: defaultIcon(button)))?.mutate()?.run {
            setTint(fg)
            val half = s * 0.14f
            val cy = s * 0.33f
            setBounds((s / 2 - half).toInt(), (cy - half).toInt(), (s / 2 + half).toInt(), (cy + half).toInt())
            draw(canvas)
        }
        paint.style = Paint.Style.FILL
        paint.color = fg
        paint.textAlign = Paint.Align.CENTER
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = s * 0.21f
        canvas.drawText(elapsed(face?.sinceMs), s / 2, s * 0.73f, paint)
    }

    companion object {
        /** Volgorde van de wijzerplaat, van links naar rechts. */
        val ORDER = listOf(WatchButton.FEED, WatchButton.SLEEP, WatchButton.DIAPER)

        val COLORS = mapOf(
            WatchButton.FEED to 0xFFF5A04A.toInt(),
            WatchButton.SLEEP to 0xFF7AA7FF.toInt(),
            WatchButton.DIAPER to 0xFF4FD1C5.toInt(),
        )

        /** Donkere vulling van de knop, zoals op de wijzerplaat. */
        fun dark(c: Int): Int =
            Color.argb(0xE6, Color.red(c) / 4, Color.green(c) / 4, Color.blue(c) / 4)

        fun defaultIcon(b: WatchButton) = when (b) {
            WatchButton.FEED -> "bottle"
            WatchButton.SLEEP -> "moon"
            WatchButton.DIAPER -> "diaper"
        }

        fun label(b: WatchButton) = when (b) {
            WatchButton.FEED -> "Eten"
            WatchButton.SLEEP -> "Slapen"
            WatchButton.DIAPER -> "Luier"
        }

        fun elapsed(sinceMs: Long?): String {
            val min = ((System.currentTimeMillis() - (sinceMs ?: return "--")) / 60_000).coerceAtLeast(0)
            return if (min < 60) "${min}m" else "${min / 60}h ${min % 60}m"
        }
    }
}
