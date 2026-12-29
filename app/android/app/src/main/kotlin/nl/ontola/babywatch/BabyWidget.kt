package nl.ontola.babywatch

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.widget.RemoteViews
import org.json.JSONArray

/**
 * Homescreenwidget: Eten, Luier en Slapen als dezelfde ronde knoppen met ring
 * als op het horloge en in de app. Een tik logt, zonder de app te openen.
 */
class BabyWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context)
        // Na een update laat Android het startsignaal soms vallen, maar de
        // widget wordt dan wel bijgewerkt. Draait er niets, dan hier starten.
        KeepAlive.ensure(context.applicationContext, "widget")
    }

    companion object {
        private const val PREFS = "babywatch_widget"
        private val SLOTS = listOf(
            Triple("feed", R.id.feed, 0xFFF5A04A.toInt()),
            Triple("diaper", R.id.diaper, 0xFF4FD1C5.toInt()),
            Triple("sleep", R.id.sleep, 0xFF7AA7FF.toInt()),
        )

        fun save(ctx: Context, json: String) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("buttons", json).apply()
            render(ctx)
        }

        fun render(ctx: Context) {
            val manager = AppWidgetManager.getInstance(ctx)
            val ids = manager.getAppWidgetIds(ComponentName(ctx, BabyWidget::class.java))
            if (ids.isEmpty()) return
            val json = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("buttons", "[]")!!
            val data = runCatching { JSONArray(json) }.getOrDefault(JSONArray())
            val views = RemoteViews(ctx.packageName, R.layout.widget_babywatch)
            for ((i, slot) in SLOTS.withIndex()) {
                val (name, viewId, color) = slot
                val o = (0 until data.length()).map { data.getJSONObject(it) }
                    .firstOrNull { it.optString("button") == name }
                val icon = o?.optString("icon")?.takeIf { it.isNotEmpty() } ?: when (name) {
                    "feed" -> "bottle"
                    "sleep" -> "moon"
                    else -> "diaper"
                }
                views.setImageViewBitmap(
                    viewId,
                    button(ctx, color, icon, o?.optString("text") ?: "--", o?.optDouble("score", 0.0) ?: 0.0),
                )
                views.setContentDescription(viewId, name)
                // Altijd stil loggen op de achtergrond, ook als de app dicht is.
                val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                val pi = PendingIntent.getBroadcast(
                    ctx, i, Intent(ctx, WidgetPressReceiver::class.java).putExtra("button", name), flags,
                )
                views.setOnClickPendingIntent(viewId, pi)
            }
            manager.updateAppWidget(ids, views)
        }

        /** Tekent één knop zoals RoundBabyButton in de app. */
        private fun button(ctx: Context, color: Int, icon: String, text: String, score: Double): Bitmap {
            val size = 240
            val full = score >= 1.0
            val fg = if (full) 0xFF111111.toInt() else color
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val c = Canvas(bmp)
            val r = size / 2f
            val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                this.color = if (full) color else Color.rgb(
                    (Color.red(color) * 0.2).toInt(), (Color.green(color) * 0.2).toInt(), (Color.blue(color) * 0.2).toInt(),
                )
            }
            val stroke = size * 0.06f
            val ringR = r - stroke / 2
            // Ring precies tegen de buitenrand: geen dun randje van de vulling
            // buiten de ring.
            c.drawCircle(r, r, r, fill)
            val rect = RectF(r - ringR, r - ringR, r + ringR, r + ringR)
            val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = stroke
                strokeCap = Paint.Cap.ROUND
            }
            // Vol: de gekleurde knop zegt genoeg, geen ring. Anders een zachte
            // ring in de eigen kleur die met de behoefte volloopt.
            if (!full) {
                c.drawArc(rect, 0f, 360f, false, ring.apply { this.color = (color and 0x00FFFFFF) or 0x40000000 })
                val sweep = (score.coerceIn(0.0, 1.0) * 360).toFloat()
                if (sweep > 0) c.drawArc(rect, -90f, sweep, false, ring.apply { this.color = color })
            }
            val res = when (icon) {
                "moon" -> R.drawable.ic_moon
                "sun" -> R.drawable.ic_sun
                "diaper" -> R.drawable.ic_diaper
                else -> R.drawable.ic_bottle
            }
            ctx.getDrawable(res)?.mutate()?.let { d ->
                val s = (size * 0.26f).toInt()
                val left = (size - s) / 2
                val top = (size * 0.24f).toInt()
                d.setBounds(left, top, left + s, top + s)
                d.setTint(fg)
                d.draw(c)
            }
            // Uren dik, minuten dun ("2h 30m"), net als op het horloge en in de app.
            fun paint(bold: Boolean) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                this.color = fg
                textSize = size * 0.18f
                typeface = Typeface.create(Typeface.DEFAULT, if (bold) Typeface.BOLD else Typeface.NORMAL)
                fontFeatureSettings = "tnum"
            }
            val y = size * 0.76f
            val split = text.indexOf(' ')
            if (split < 0) {
                c.drawText(text, r, y, paint(true).apply { textAlign = Paint.Align.CENTER })
            } else {
                val head = text.substring(0, split + 1)
                val tail = text.substring(split + 1)
                val pb = paint(true)
                val pn = paint(false)
                val wb = pb.measureText(head)
                val x = r - (wb + pn.measureText(tail)) / 2
                c.drawText(head, x, y, pb)
                c.drawText(tail, x + wb, y, pn)
            }
            return bmp
        }
    }
}

/** Een tik op een widgetknop: via de gedeelde engine loggen. */
class WidgetPressReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val button = intent.getStringExtra("button") ?: return
        Channels.press(context.applicationContext, button)
        // Na een tik mag de dienst meestal wel starten, ook als dat vanaf de
        // achtergrond eerder geweigerd werd.
        KeepAlive.ensure(context.applicationContext, "widgettik")
    }
}
