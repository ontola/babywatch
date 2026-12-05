package nl.ontola.babywatch.wear

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.view.MotionEvent
import android.view.View
import androidx.core.content.ContextCompat
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchDashboard
import uniffi.babywatch_core.WatchLevel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.hypot
import kotlin.math.min

/**
 * Het app-scherm in de stijl van watchface C2: tijd bovenin, drie ronde
 * knoppen met een behoefte-ring. Alles binnen de ronde rand.
 */
class BabyFaceView(context: Context) : View(context) {
    var dashboard: WatchDashboard? = null
        set(value) { field = value; invalidate() }

    /** Tekst als er (nog) geen dashboard is, bijvoorbeeld "koppel eerst". */
    var message: String? = null
        set(value) { field = value; invalidate() }

    var onPress: ((WatchButton) -> Unit)? = null

    /** Camerabeeld (vierkant) als achtergrond, zoals op de watchface. */
    var camera: android.graphics.Bitmap? = null
        set(value) { field = value; invalidate() }

    /** Kleine statusregel onderaan: verbonden, zoeken, of een fout. */
    var status: String? = null
        set(value) { field = value; invalidate() }

    private val bg = Color.BLACK
    private val colors = mapOf(
        WatchButton.FEED to Color.parseColor("#F5A04A"),
        WatchButton.SLEEP to Color.parseColor("#7AA7FF"),
        WatchButton.DIAPER to Color.parseColor("#4FD1C5"),
    )
    private val order = listOf(WatchButton.FEED, WatchButton.SLEEP, WatchButton.DIAPER)

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
    }
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textAlign = Paint.Align.CENTER
    }
    private val clock = SimpleDateFormat("HH:mm", Locale.getDefault())
    private val centers = mutableMapOf<WatchButton, Triple<Float, Float, Float>>()

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val s = min(w, h) / 450f // ontworpen op 450x450, net als de watchface
        canvas.drawColor(bg)
        camera?.let { cam ->
            val dst = RectF(0f, 0f, w, h)
            canvas.drawBitmap(cam, null, dst, Paint(Paint.FILTER_BITMAP_FLAG))
            canvas.drawColor(Color.parseColor("#66000000"))
        }

        text.typeface = android.graphics.Typeface.create("sans-serif-light", android.graphics.Typeface.NORMAL)
        text.textSize = 84f * s
        text.color = Color.WHITE
        canvas.drawText(clock.format(Date()), w / 2, 150f * s, text)

        val d = dashboard
        if (d == null) {
            drawMessage(canvas, s)
            drawStatus(canvas, s)
            return
        }

        text.typeface = android.graphics.Typeface.DEFAULT
        text.textSize = 22f * s
        text.color = Color.parseColor("#B0FFFFFF")
        val slept = d.sleptLast6hMinutes
        canvas.drawText("slaap 6u  ${slept / 60}:${"%02d".format(slept % 60)}", w / 2, 192f * s, text)

        val r = 50f * s
        val xs = listOf(115f, 225f, 335f)
        centers.clear()
        for ((i, b) in order.withIndex()) {
            val face = d.faces.firstOrNull { it.button == b } ?: continue
            val cx = (xs[i] + (w / s - 450f) / 2) * s
            val cy = 300f * s
            centers[b] = Triple(cx, cy, r)
            val color = colors.getValue(b)
            val score = face.needScore.toFloat().coerceIn(0f, 1f)
            val now = face.needLevel == WatchLevel.NOW

            fill.color = if (now) color else Color.parseColor("#CC1B1F26")
            canvas.drawCircle(cx, cy, r, fill)

            ring.strokeWidth = 7f * s
            ring.color = Color.parseColor("#40FFFFFF")
            val box = RectF(cx - r + 4 * s, cy - r + 4 * s, cx + r - 4 * s, cy + r - 4 * s)
            canvas.drawArc(box, 0f, 360f, false, ring)
            if (b != WatchButton.DIAPER && score > 0f) {
                ring.color = if (now) Color.WHITE else color
                canvas.drawArc(box, -90f, 360f * score, false, ring)
            }

            val icon = ContextCompat.getDrawable(context, SmartButtonComplication.iconFor(face.icon))?.mutate()
            if (icon != null) {
                val half = (14f * s).toInt()
                icon.setTint(if (now) bg else color)
                icon.setBounds(cx.toInt() - half, (cy - 26f * s).toInt() - half, cx.toInt() + half, (cy - 26f * s).toInt() + half)
                icon.draw(canvas)
            }
            text.textSize = 26f * s
            text.color = if (now) bg else Color.WHITE
            text.typeface = android.graphics.Typeface.DEFAULT_BOLD
            canvas.drawText(face.elapsed, cx, cy + 22f * s, text)
        }
        drawStatus(canvas, s)
    }

    private fun drawStatus(canvas: Canvas, s: Float) {
        val msg = status ?: return
        text.typeface = android.graphics.Typeface.DEFAULT
        text.textSize = 17f * s
        text.color = Color.parseColor("#B0FFFFFF")
        canvas.drawText(msg, width / 2f, 395f * s, text)
    }

    private fun drawMessage(canvas: Canvas, s: Float) {
        val logo = ContextCompat.getDrawable(context, R.drawable.ic_launcher_foreground)
        val size = (120f * s).toInt()
        val cx = width / 2
        logo?.setBounds(cx - size / 2, (175f * s).toInt(), cx + size / 2, (175f * s).toInt() + size)
        logo?.draw(canvas)

        // Ruim binnen de ronde rand blijven: 62% van de breedte.
        val msg = message ?: return
        text.typeface = android.graphics.Typeface.DEFAULT
        text.textSize = 22f * s
        text.color = Color.parseColor("#DDFFFFFF")
        text.textAlign = Paint.Align.LEFT
        val boxWidth = (width * 0.62f).toInt()
        val layout = StaticLayout.Builder.obtain(msg, 0, msg.length, text, boxWidth)
            .setAlignment(Layout.Alignment.ALIGN_CENTER)
            .build()
        canvas.save()
        canvas.translate((width - boxWidth) / 2f, 305f * s)
        layout.draw(canvas)
        canvas.restore()
        text.textAlign = Paint.Align.CENTER
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.action != MotionEvent.ACTION_UP) return true
        for ((b, c) in centers) {
            if (hypot(event.x - c.first, event.y - c.second) <= c.third * 1.15f) {
                performHapticFeedback(android.view.HapticFeedbackConstants.CONFIRM)
                onPress?.invoke(b)
                return true
            }
        }
        return true
    }
}
