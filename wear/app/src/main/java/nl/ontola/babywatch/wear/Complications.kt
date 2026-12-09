package nl.ontola.babywatch.wear

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicString
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.DynamicComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchFace
import java.time.Instant

/**
 * Een slimme knop als complicatie: icoon, tijd sinds de laatste keer (telt zelf
 * door, ook als de app slaapt) en een ring voor de behoefte. Een tik logt.
 */
abstract class SmartButtonComplication(private val button: WatchButton) :
    SuspendingComplicationDataSourceService() {

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? {
        // Net getikt: meteen de nieuwe stand tonen, zonder op de kern te wachten.
        Core.pending[button]?.let { at ->
            val old = Core.cached?.faces?.firstOrNull { it.button == button }
            return build(this, button, optimistic(button, old, at), request.complicationType)
        }
        val face = Core.dashboard(this)?.faces?.firstOrNull { it.button == button }
        // Vangnet voor als een seintje van de telefoon niet aankwam.
        SyncReceiver.ifStale(this, "vangnet")
        return build(this, button, face, request.complicationType)
    }

    override fun getPreviewData(type: ComplicationType): ComplicationData? =
        build(this, button, null, type, preview = true)

    companion object {
        private val services = listOf(
            FeedComplicationService::class.java,
            SleepComplicationService::class.java,
            DiaperComplicationService::class.java,
        )

        /** Laat de watchface alle drie de knoppen opnieuw tekenen. */
        fun requestUpdateAll(context: Context) {
            for (s in services) {
                ComplicationDataSourceUpdateRequester
                    .create(context, ComponentName(context, s))
                    .requestUpdateAll()
            }
        }

        /** Hoe de knop eruitziet direct na een tik: teller op nul, ring leeg. */
        fun optimistic(button: WatchButton, old: WatchFace?, at: Long): WatchFace {
            val icon = when {
                button != WatchButton.SLEEP -> old?.icon ?: if (button == WatchButton.FEED) "bottle" else "diaper"
                old?.icon == "sun" -> "moon"
                else -> "sun"
            }
            return WatchFace(
                button = button,
                icon = icon,
                elapsed = "0:00",
                description = old?.description ?: "",
                sinceMs = at,
                needScore = 0.0,
                needLevel = old?.needLevel ?: uniffi.babywatch_core.WatchLevel.CALM,
            )
        }

        fun iconFor(icon: String?): Int = when (icon) {
            "moon" -> R.drawable.ic_moon
            "sun" -> R.drawable.ic_sun
            "diaper" -> R.drawable.ic_diaper
            else -> R.drawable.ic_bottle
        }

        private fun tap(context: Context, button: WatchButton): PendingIntent {
            val intent = Intent(context, LogReceiver::class.java)
                .putExtra(LogReceiver.EXTRA_BUTTON, button.name)
            return PendingIntent.getBroadcast(
                context,
                button.ordinal,
                intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }

        private fun plain(s: String): ComplicationText = PlainComplicationText.Builder(s).build()

        /** "2h" en "30m" (of "45m" en ""), live doorgeteld door het horloge zelf. */
        fun elapsedTexts(sinceMs: Long): Pair<ComplicationText, ComplicationText> {
            val elapsed = DynamicInstant.withSecondsPrecision(Instant.ofEpochMilli(sinceMs))
                .durationUntil(DynamicInstant.platformTimeWithSecondsPrecision())
            val hours = elapsed.toIntHours()
            val minutes = elapsed.minutesPart
            val m = minutes.format().concat(DynamicString.constant("m"))
            val main = DynamicString.onCondition(hours.gt(0))
                .use(hours.format().concat(DynamicString.constant("h")))
                .elseUse(m)
            val sub = DynamicString.onCondition(hours.gt(0))
                .use(m)
                .elseUse(DynamicString.constant(""))
            // Terugval voor oudere horloges: de stand van nu, zonder doortellen.
            val mins = ((System.currentTimeMillis() - sinceMs).coerceAtLeast(0) / 60_000)
            val (fbMain, fbSub) =
                if (mins >= 60) "${mins / 60}h" to "${mins % 60}m" else "${mins}m" to ""
            return DynamicComplicationText(main, fbMain) to DynamicComplicationText(sub, fbSub)
        }

        fun build(
            context: Context,
            button: WatchButton,
            face: WatchFace?,
            type: ComplicationType,
            preview: Boolean = false,
        ): ComplicationData? {
            val defaultIcon = when (button) {
                WatchButton.FEED -> "bottle"
                WatchButton.SLEEP -> "moon"
                WatchButton.DIAPER -> "diaper"
            }
            val image = MonochromaticImage.Builder(
                Icon.createWithResource(context, iconFor(face?.icon ?: defaultIcon)),
            ).build()
            val since = face?.sinceMs
            // Uren dik in TEXT, minuten dun in TITLE ("2h" + "30m"). Onder het uur
            // alleen de minuten in TEXT en een lege TITLE. Telt live door op het horloge.
            val (text, title) = when {
                preview -> plain("2h") to plain("10m")
                since != null -> elapsedTexts(since)
                else -> plain("--") to plain("")
            }
            val description = PlainComplicationText.Builder(
                face?.description ?: context.getString(R.string.not_set_up),
            ).build()
            val tap = tap(context, button)

            return when (type) {
                ComplicationType.RANGED_VALUE -> RangedValueComplicationData.Builder(
                    value = ((face?.needScore ?: if (preview) 0.7 else 0.0).coerceIn(0.0, 1.0) * 100).toFloat(),
                    min = 0f,
                    max = 100f,
                    contentDescription = description,
                )
                    .setText(text)
                    .setTitle(title)
                    .setMonochromaticImage(image)
                    .setTapAction(tap)
                    .build()
                ComplicationType.SHORT_TEXT -> ShortTextComplicationData.Builder(text, description)
                    .setTitle(title)
                    .setMonochromaticImage(image)
                    .setTapAction(tap)
                    .build()
                else -> null
            }
        }
    }
}

class FeedComplicationService : SmartButtonComplication(WatchButton.FEED)
class SleepComplicationService : SmartButtonComplication(WatchButton.SLEEP)
class DiaperComplicationService : SmartButtonComplication(WatchButton.DIAPER)
