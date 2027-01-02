package nl.ontola.babywatch.wear

import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.ColorProp
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DeviceParametersBuilders.DeviceParameters
import androidx.wear.protolayout.DimensionBuilders.degrees
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.LayoutElementBuilders.Arc
import androidx.wear.protolayout.LayoutElementBuilders.ArcLine
import androidx.wear.protolayout.LayoutElementBuilders.Box
import androidx.wear.protolayout.LayoutElementBuilders.Column
import androidx.wear.protolayout.LayoutElementBuilders.FontStyle
import androidx.wear.protolayout.LayoutElementBuilders.Image
import androidx.wear.protolayout.LayoutElementBuilders.LayoutElement
import androidx.wear.protolayout.LayoutElementBuilders.Row
import androidx.wear.protolayout.LayoutElementBuilders.Spacer
import androidx.wear.protolayout.LayoutElementBuilders.Text
import androidx.wear.protolayout.ModifiersBuilders.Background
import androidx.wear.protolayout.ModifiersBuilders.Clickable
import androidx.wear.protolayout.ModifiersBuilders.Corner
import androidx.wear.protolayout.ModifiersBuilders.Modifiers
import androidx.wear.protolayout.ModifiersBuilders.Padding
import androidx.wear.protolayout.ModifiersBuilders.Semantics
import androidx.wear.protolayout.TypeBuilders.StringLayoutConstraint
import androidx.wear.protolayout.TypeBuilders.StringProp
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicColor
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicDuration
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicString
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchFace
import java.time.Instant

/** Wat de tegel over het camerabeeld weet. */
class TileCamera(
    val configured: Boolean,
    /** Wanneer het beeld gemaakt is; null als er nog geen beeld is. */
    val at: Long?,
    /** Sinds wanneer er een nieuw beeld laadt; null als dat niet zo is. */
    val loadingSince: Long?,
    val error: String?,
)

/**
 * De indeling van de tegel, gelijk aan de wijzerplaat en [LiveScreen]. Maten
 * zijn die van de wijzerplaat (450 breed), omgerekend naar dit scherm.
 */
class TileLayout(private val packageName: String, device: DeviceParameters) {
    private val u = minOf(device.screenWidthDp, device.screenHeightDp).takeIf { it > 0 }?.div(450f) ?: 0.5f
    private val fontScale = device.fontScale.takeIf { it > 0f } ?: 1f

    private fun size(n: Float) = dp(n * u)

    /** De knoppen groeien niet mee met de letterinstelling, dus de tekst erin ook niet. */
    private fun font(n: Float, color: ColorProp, bold: Boolean = false) = FontStyle.Builder()
        .setSize(sp(n * u / fontScale))
        .setColor(color)
        .apply { if (bold) setWeight(LayoutElementBuilders.FONT_WEIGHT_BOLD) }
        .build()

    fun layout(faces: List<WatchFace>, camera: TileCamera): LayoutElement {
        val screen = Box.Builder().setWidth(expand()).setHeight(expand())
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_TOP)
            .setModifiers(
                Modifiers.Builder()
                    .setBackground(Background.Builder().setColor(argb(0xFF000000.toInt())).build())
                    // Overal naast de knoppen: live beeld en geluid, net als
                    // een tik op de achtergrond van de wijzerplaat.
                    .setClickable(openLive())
                    .setSemantics(Semantics.Builder().setContentDescription("Babycamera, tik voor live beeld").build())
                    .build(),
            )
        if (camera.at != null) {
            screen.addContent(
                Image.Builder().setResourceId(CAMERA).setWidth(expand()).setHeight(expand())
                    .setContentScaleMode(LayoutElementBuilders.CONTENT_SCALE_MODE_CROP).build(),
            )
            // Lichte waas, zodat knoppen en tekst leesbaar blijven.
            screen.addContent(
                Box.Builder().setWidth(expand()).setHeight(expand())
                    .setModifiers(
                        Modifiers.Builder()
                            .setBackground(Background.Builder().setColor(argb(0x33000000)).build()).build(),
                    ).build(),
            )
        }
        status(camera)?.let {
            screen.addContent(column(26f, it))
        }
        val row = Row.Builder().setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
        SmartButtonView.ORDER.forEachIndexed { i, b ->
            if (i > 0) row.addContent(Spacer.Builder().setWidth(size(6f)).build())
            row.addContent(button(b, faces.firstOrNull { it.button == b }))
        }
        screen.addContent(column(272f, row.build()))
        return screen.build()
    }

    /** [content] gecentreerd, op [top] van de bovenkant. */
    private fun column(top: Float, content: LayoutElement): LayoutElement =
        Column.Builder().setWidth(expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(Spacer.Builder().setHeight(size(top)).build())
            .addContent(content)
            .build()

    private fun openLive() = Clickable.Builder()
        .setId(CAMERA)
        .setOnClick(
            ActionBuilders.LaunchAction.Builder()
                .setAndroidActivity(
                    ActionBuilders.AndroidActivity.Builder()
                        .setPackageName(packageName)
                        .setClassName(LiveActivity::class.java.name)
                        .build(),
                ).build(),
        ).build()

    private fun status(camera: TileCamera): LayoutElement? {
        if (!camera.configured) return null
        val lines = Column.Builder().setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setModifiers(
                Modifiers.Builder()
                    .setBackground(
                        Background.Builder().setColor(argb(0xA6000000.toInt()))
                            .setCorner(Corner.Builder().setRadius(size(30f)).build()).build(),
                    )
                    .setPadding(
                        Padding.Builder().setStart(size(18f)).setEnd(size(18f)).setTop(size(7f)).setBottom(size(7f)).build(),
                    ).build(),
            )
        fun line(text: Text.Builder, color: ColorProp, bold: Boolean) {
            lines.addContent(text.setFontStyle(font(23f, color, bold)).build())
        }
        val white = argb(WHITE)
        val failed = camera.error != null && camera.loadingSince == null
        when {
            camera.at == null && camera.loadingSince != null ->
                line(Text.Builder().setText("Beeld laden…"), argb(Freshness.LOADING), true)
            camera.at == null -> {
                line(Text.Builder().setText(camera.error ?: "Nog geen beeld"), argb(Freshness.FAILED), true)
                line(Text.Builder().setText("Tik voor live"), white, false)
            }
            else -> {
                if (camera.loadingSince != null) {
                    line(loadingText(camera.loadingSince), argb(Freshness.LOADING), true)
                } else if (failed) {
                    line(Text.Builder().setText("Geen verbinding"), argb(Freshness.FAILED), true)
                }
                line(ageText(camera.at), if (failed) white else ageColor(camera.at), false)
            }
        }
        return lines.build()
    }

    private fun button(button: WatchButton, face: WatchFace?): LayoutElement {
        val color = SmartButtonView.COLORS.getValue(button)
        val d = 112f
        val score = (face?.needScore ?: 0.0).coerceIn(0.0, 1.0)
        val full = score >= 1.0
        val fg = argb(if (full) 0xFF111111.toInt() else color)
        val box = Box.Builder()
            .setWidth(size(d))
            .setHeight(size(d))
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(
                Modifiers.Builder()
                    .setBackground(
                        Background.Builder()
                            .setColor(argb(if (full) color else SmartButtonView.dark(color)))
                            .setCorner(Corner.Builder().setRadius(size(d / 2)).build())
                            .build(),
                    )
                    .setClickable(
                        Clickable.Builder().setId(button.name)
                            .setOnClick(ActionBuilders.LoadAction.Builder().build()).build(),
                    )
                    .setSemantics(
                        Semantics.Builder().setContentDescription(SmartButtonView.label(button)).build(),
                    )
                    .build(),
            )
        // Vol: de gekleurde knop zegt genoeg, geen ring. Anders een zachte ring
        // in de eigen kleur die met de behoefte volloopt.
        if (!full) {
            box.addContent(arc(360f, (color and 0x00FFFFFF) or 0x40000000))
            if (score > 0) box.addContent(arc((score * 360).toFloat(), color))
        }
        box.addContent(
            Column.Builder().setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
                .addContent(
                    Image.Builder()
                        .setResourceId(face?.icon ?: SmartButtonView.defaultIcon(button))
                        .setWidth(size(32f))
                        .setHeight(size(32f))
                        .setColorFilter(LayoutElementBuilders.ColorFilter.Builder().setTint(fg).build())
                        .build(),
                )
                .addContent(elapsedText(face).setFontStyle(font(23f, fg, bold = true)).build())
                .build(),
        )
        return box.build()
    }

    private fun arc(length: Float, color: Int): LayoutElement =
        Arc.Builder()
            .setAnchorAngle(degrees(0f))
            .setAnchorType(LayoutElementBuilders.ARC_ANCHOR_START)
            .addContent(
                ArcLine.Builder().setLength(degrees(length)).setThickness(size(6f)).setColor(argb(color)).build(),
            ).build()

    companion object {
        const val CAMERA = "camera"
        private const val WHITE = 0xFFFFFFFF.toInt()

        /** Langer "laden" dan dit gelooft niemand; dan is de tegel stilgezet voor het antwoord kwam. */
        private const val LOADING_MAX_S = 15

        private fun since(at: Long): DynamicDuration = DynamicInstant.withSecondsPrecision(Instant.ofEpochMilli(at))
            .durationUntil(DynamicInstant.platformTimeWithSecondsPrecision())

        /** [longest] bepaalt de breedte: neem hem ruim, want wat niet past valt weg. */
        private fun live(now: String, text: DynamicString, longest: String, align: Int) = Text.Builder()
            .setText(StringProp.Builder(now).setDynamicValue(text).build())
            .setLayoutConstraintsForDynamicText(
                StringLayoutConstraint.Builder(longest).setAlignment(align).build(),
            )

        /**
         * De tijd telt op het horloge zelf door. Een tegel wordt maar af en toe
         * opnieuw getekend; met vaste tekst stond er een uur later nog "3m".
         */
        fun elapsedText(face: WatchFace?): Text.Builder {
            val at = face?.sinceMs ?: return Text.Builder().setText("--")
            val d = since(at)
            val hours = d.toIntHours()
            val m = d.minutesPart.format().concat(DynamicString.constant("m"))
            val text = DynamicString.onCondition(hours.gt(0))
                .use(hours.format().concat(DynamicString.constant("h ")).concat(m))
                .elseUse(m)
            return live(SmartButtonView.elapsed(at), text, "00h 00m", LayoutElementBuilders.TEXT_ALIGN_CENTER)
        }

        /** Hoe oud het beeld is, telt ook zelf door. */
        private fun ageText(at: Long): Text.Builder {
            val d = since(at)
            val text = DynamicString.onCondition(d.toIntMinutes().lt(1))
                .use(DynamicString.constant("Nieuw beeld"))
                .elseUse(
                    DynamicString.onCondition(d.toIntHours().lt(1))
                        .use(d.toIntMinutes().format().concat(DynamicString.constant(" min oud")))
                        .elseUse(d.toIntHours().format().concat(DynamicString.constant(" uur oud"))),
                )
            val fresh = System.currentTimeMillis() - at < 60_000
            return live(if (fresh) "Nieuw beeld" else Freshness.age(at), text, "Nieuw beeld ..", LayoutElementBuilders.TEXT_ALIGN_CENTER)
        }

        private fun ageColor(at: Long): ColorProp = ColorProp.Builder(WHITE)
            .setDynamicValue(
                DynamicColor.onCondition(since(at).toIntMinutes().lt(1))
                    .use(DynamicColor.constant(Freshness.LIVE))
                    .elseUse(DynamicColor.constant(WHITE)),
            ).build()

        private fun loadingText(from: Long): Text.Builder {
            val text = DynamicString.onCondition(since(from).toIntSeconds().lt(LOADING_MAX_S))
                .use(DynamicString.constant("Beeld laden…"))
                .elseUse(DynamicString.constant("Niet ververst"))
            return live("Beeld laden…", text, "Beeld laden… ..", LayoutElementBuilders.TEXT_ALIGN_CENTER)
        }
    }
}
