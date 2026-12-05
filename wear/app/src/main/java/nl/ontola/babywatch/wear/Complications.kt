package nl.ontola.babywatch.wear

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.CountUpTimeReference
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.TimeDifferenceComplicationText
import androidx.wear.watchface.complications.data.TimeDifferenceStyle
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
            val text: ComplicationText = when {
                preview -> PlainComplicationText.Builder("2:10").build()
                since != null -> TimeDifferenceComplicationText.Builder(
                    TimeDifferenceStyle.SHORT_DUAL_UNIT,
                    CountUpTimeReference(Instant.ofEpochMilli(since)),
                ).build()
                else -> PlainComplicationText.Builder("--").build()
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
                    .setMonochromaticImage(image)
                    .setTapAction(tap)
                    .build()
                ComplicationType.SHORT_TEXT -> ShortTextComplicationData.Builder(text, description)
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
