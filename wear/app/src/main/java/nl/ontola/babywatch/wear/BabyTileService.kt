package nl.ontola.babywatch.wear

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import androidx.concurrent.futures.SuspendToFutureAdapter
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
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
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.protolayout.TypeBuilders
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicString
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchFace
import java.io.ByteArrayOutputStream
import java.time.Instant

/**
 * Tegel voor wie een eigen wijzerplaat houdt: opzij vegen en je ziet de
 * babycamera en daaronder Eten, Luier en Slapen, net als in de telefoon-app.
 * Dezelfde ronde knoppen met ring als op de watchface; een tik logt.
 */
class BabyTileService : TileService() {

    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> =
        SuspendToFutureAdapter.launchFuture(Dispatchers.IO) {
            // Zolang we tekenen mag een sync die net klaar is het proces niet stoppen:
            // dan bleef de oude tegel staan.
            Core.drawing.incrementAndGet()
            try {
                tile(requestParams)
            } finally {
                Core.drawing.decrementAndGet()
            }
        }

    private suspend fun tile(requestParams: RequestBuilders.TileRequest): TileBuilders.Tile {
        val ctx = applicationContext
        // Tik op een rij: loggen, daarna de nieuwe stand tekenen.
        val clicked = requestParams.currentState.lastClickableId
        runCatching { WatchButton.valueOf(clicked) }.getOrNull()?.let { b ->
            Core.busy.incrementAndGet()
            try {
                Core.queueTap(ctx, b)
                if (Core.storeTaps(ctx)) SyncReceiver.send(ctx, "tik op tegel")
            } finally {
                Core.busy.decrementAndGet()
            }
            SmartButtonComplication.requestUpdateAll(ctx)
        } ?: SyncReceiver.ifStale(ctx, "tegel", 5 * 60_000L)
        val faces = Core.dashboard(ctx)?.faces.orEmpty()
        val frame = cameraFrame(ctx)
        return TileBuilders.Tile.Builder()
            .setResourcesVersion(version(frame))
            .setFreshnessIntervalMillis(5 * 60_000)
            .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(layout(faces, frame)))
            .build()
    }

    override fun onTileResourcesRequest(
        requestParams: RequestBuilders.ResourcesRequest,
    ): ListenableFuture<ResourceBuilders.Resources> = SuspendToFutureAdapter.launchFuture(Dispatchers.IO) {
        val b = ResourceBuilders.Resources.Builder().setVersion(requestParams.version)
        for ((id, res) in ICONS) {
            b.addIdToImageMapping(
                id,
                ResourceBuilders.ImageResource.Builder()
                    .setAndroidResourceByResId(
                        ResourceBuilders.AndroidImageResourceByResId.Builder().setResourceId(res).build(),
                    ).build(),
            )
        }
        // Het beeld komt van schijf, niet uit het geheugen: het systeem vraagt
        // de resources soms op nadat het proces van de tegel opnieuw is gestart.
        encoded(applicationContext)?.let { (bytes, w, h) ->
            b.addIdToImageMapping(
                CAMERA,
                ResourceBuilders.ImageResource.Builder()
                    .setInlineResource(
                        ResourceBuilders.InlineImageResource.Builder()
                            .setData(bytes)
                            .setWidthPx(w)
                            .setHeightPx(h)
                            .setFormat(ResourceBuilders.IMAGE_FORMAT_UNDEFINED)
                            .build(),
                    ).build(),
            )
        }
        b.build()
    }

    /**
     * Het camerabeeld voor de tegel. Altijd meteen het nieuwste beeld dat al
     * op het horloge staat (hetzelfde als op de wijzerplaat), ook als de
     * camera nu niet bereikbaar is. Is dat ouder dan een minuut en staat het
     * scherm aan, dan kort zelf een vers beeld proberen; duurt dat te lang,
     * dan tekent de tegel zichzelf opnieuw zodra het binnen is.
     */
    private suspend fun cameraFrame(ctx: Context): java.io.File? {
        val saved = CameraComplicationService.newestSaved(ctx)
        val old = saved == null || System.currentTimeMillis() - saved.lastModified() > 60_000
        val screenOn = ctx.getSystemService(android.os.PowerManager::class.java)?.isInteractive ?: false
        if (old && screenOn && ConfigStore.of(ctx).hasCamera) {
            fetchJob(ctx)?.let { withTimeoutOrNull(2_500) { it.join() } }
        }
        return CameraComplicationService.newestSaved(ctx)
    }

    private fun version(frame: java.io.File?) = "v2-${frame?.lastModified() ?: 0}"

    private fun layout(faces: List<WatchFace>, frame: java.io.File?): LayoutElement {
        val col = Column.Builder()
            .setWidth(expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
        if (frame != null) {
            col.addContent(
                Image.Builder()
                    .setResourceId(CAMERA)
                    .setWidth(dp(110f))
                    .setHeight(dp(62f))
                    .setContentScaleMode(LayoutElementBuilders.CONTENT_SCALE_MODE_CROP)
                    .setModifiers(
                        ModifiersBuilders.Modifiers.Builder()
                            .setBackground(
                                ModifiersBuilders.Background.Builder()
                                    .setCorner(ModifiersBuilders.Corner.Builder().setRadius(dp(12f)).build())
                                    .build(),
                            )
                            // Tik op het beeld: live beeld en geluid, net als
                            // een tik op de achtergrond van de wijzerplaat.
                            .setClickable(
                                ModifiersBuilders.Clickable.Builder()
                                    .setId(CAMERA)
                                    .setOnClick(
                                        ActionBuilders.LaunchAction.Builder()
                                            .setAndroidActivity(
                                                ActionBuilders.AndroidActivity.Builder()
                                                    .setPackageName(packageName)
                                                    .setClassName(LiveActivity::class.java.name)
                                                    .build(),
                                            ).build(),
                                    ).build(),
                            ).build(),
                    ).build(),
            )
            // Oud beeld: zeggen hoe oud, zoals de wijzerplaat dat ook doet.
            val mins = (System.currentTimeMillis() - frame.lastModified()) / 60_000
            if (mins >= 5) {
                val age = when {
                    mins < 60 -> "$mins min geleden"
                    mins < 48 * 60 -> "${mins / 60} uur geleden"
                    else -> "${mins / (24 * 60)} dagen geleden"
                }
                col.addContent(
                    Text.Builder().setText(age)
                        .setFontStyle(FontStyle.Builder().setSize(sp(10f)).setColor(argb(MUTED)).build())
                        .build(),
                )
            }
            col.addContent(Spacer.Builder().setHeight(dp(6f)).build())
        }
        for (b in ORDER) {
            col.addContent(row(b, faces.firstOrNull { it.button == b }))
            col.addContent(Spacer.Builder().setHeight(dp(3f)).build())
        }
        return Box.Builder()
            .setWidth(expand())
            .setHeight(expand())
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .addContent(col.build())
            .build()
    }

    /** Eén rij: label en tijd links, de ronde knop van de watchface rechts. */
    private fun row(button: WatchButton, face: WatchFace?): LayoutElement {
        val color = COLORS.getValue(button)
        val label = when (button) {
            WatchButton.FEED -> "Eten"
            WatchButton.DIAPER -> "Luier"
            WatchButton.SLEEP -> "Slapen"
        }
        val text = Column.Builder()
            .setWidth(dp(70f))
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_START)
            .addContent(
                Text.Builder().setText(label)
                    .setFontStyle(FontStyle.Builder().setSize(sp(11f)).setColor(argb(MUTED)).build())
                    .build(),
            )
            .addContent(
                elapsedText(face)
                    .setFontStyle(
                        FontStyle.Builder().setSize(sp(16f)).setColor(argb(color))
                            .setWeight(LayoutElementBuilders.FONT_WEIGHT_BOLD).build(),
                    ).build(),
            )
            .build()
        return Row.Builder()
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(
                ModifiersBuilders.Modifiers.Builder()
                    .setClickable(
                        ModifiersBuilders.Clickable.Builder()
                            .setId(button.name)
                            .setOnClick(ActionBuilders.LoadAction.Builder().build())
                            .build(),
                    ).build(),
            )
            .addContent(text)
            .addContent(Spacer.Builder().setWidth(dp(8f)).build())
            .addContent(ring(button, face, color))
            .build()
    }

    private fun ring(button: WatchButton, face: WatchFace?, color: Int): LayoutElement {
        val size = 38f
        val score = (face?.needScore ?: 0.0).coerceIn(0.0, 1.0)
        val full = score >= 1.0
        val box = Box.Builder()
            .setWidth(dp(size))
            .setHeight(dp(size))
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(
                ModifiersBuilders.Modifiers.Builder()
                    .setBackground(
                        ModifiersBuilders.Background.Builder()
                            .setColor(argb(if (full) color else dark(color)))
                            .setCorner(ModifiersBuilders.Corner.Builder().setRadius(dp(size / 2)).build())
                            .build(),
                    ).build(),
            )
        // Vol: de gekleurde knop zegt genoeg, geen ring. Anders een zachte ring
        // in de eigen kleur die met de behoefte volloopt.
        if (!full) {
            box.addContent(arc(360f, (color and 0x00FFFFFF) or 0x40000000))
            if (score > 0) box.addContent(arc((score * 360).toFloat(), color))
        }
        val icon = when (face?.icon) {
            "sun" -> "sun"
            null -> when (button) {
                WatchButton.FEED -> "bottle"
                WatchButton.SLEEP -> "moon"
                WatchButton.DIAPER -> "diaper"
            }
            else -> face.icon
        }
        box.addContent(
            Image.Builder()
                .setResourceId(icon)
                .setWidth(dp(18f))
                .setHeight(dp(18f))
                .setColorFilter(
                    LayoutElementBuilders.ColorFilter.Builder()
                        .setTint(argb(if (full) 0xFF111111.toInt() else color)).build(),
                ).build(),
        )
        return box.build()
    }

    private fun arc(length: Float, color: Int): LayoutElement =
        Arc.Builder()
            .setAnchorAngle(degrees(0f))
            .setAnchorType(LayoutElementBuilders.ARC_ANCHOR_START)
            .addContent(
                ArcLine.Builder()
                    .setLength(degrees(length))
                    .setThickness(dp(3f))
                    .setColor(argb(color))
                    .build(),
            ).build()

    companion object {
        private const val CAMERA = "camera"
        private const val MUTED = 0xFF9AA3AF.toInt()
        private val ORDER = listOf(WatchButton.FEED, WatchButton.DIAPER, WatchButton.SLEEP)
        private val COLORS = mapOf(
            WatchButton.FEED to 0xFFF5A04A.toInt(),
            WatchButton.SLEEP to 0xFF7AA7FF.toInt(),
            WatchButton.DIAPER to 0xFF4FD1C5.toInt(),
        )
        private val ICONS = mapOf(
            "bottle" to R.drawable.ic_bottle,
            "moon" to R.drawable.ic_moon,
            "sun" to R.drawable.ic_sun,
            "diaper" to R.drawable.ic_diaper,
        )

        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        @Volatile private var fetching: Job? = null
        @Volatile private var fetchedAt = 0L

        /**
         * Eén ophaalpoging tegelijk en hooguit één per minuut, zodat vaak
         * opzij vegen de batterij niet leeg trekt. Lukt het, dan tekenen
         * wijzerplaat en tegel het nieuwe beeld.
         */
        @Synchronized
        private fun fetchJob(ctx: Context): Job? {
            fetching?.takeIf { it.isActive }?.let { return it }
            if (System.currentTimeMillis() - fetchedAt < 60_000) return null
            fetchedAt = System.currentTimeMillis()
            val app = ctx.applicationContext
            return scope.launch {
                if (CameraComplicationService.snapshot(app) != null) CameraComplicationService.requestUpdate(app)
            }.also { fetching = it }
        }

        /** Klein JPEG-beeld voor de tegel, gemaakt van het nieuwste beeld op schijf. */
        private fun encoded(ctx: Context): Triple<ByteArray, Int, Int>? {
            val f = CameraComplicationService.newestSaved(ctx) ?: return null
            val bmp = BitmapFactory.decodeFile(f.path) ?: return null
            val small = Bitmap.createScaledBitmap(bmp, 200, 200, true)
            val out = ByteArrayOutputStream()
            small.compress(Bitmap.CompressFormat.JPEG, 80, out)
            return Triple(out.toByteArray(), small.width, small.height)
        }

        fun requestUpdate(context: Context) {
            runCatching { TileService.getUpdater(context).requestUpdate(BabyTileService::class.java) }
        }

        /** Donkere vulling van de knop, zoals op de watchface. */
        private fun dark(c: Int): Int =
            Color.argb(0xE6, Color.red(c) / 4, Color.green(c) / 4, Color.blue(c) / 4)

        /**
         * De tijd telt op het horloge zelf door. Een tegel wordt maar af en toe
         * opnieuw getekend; met vaste tekst stond er een uur later nog "3m".
         */
        fun elapsedText(face: WatchFace?): Text.Builder {
            val now = elapsed(face?.elapsed)
            val since = face?.sinceMs ?: return Text.Builder().setText(now)
            val d = DynamicInstant.withSecondsPrecision(Instant.ofEpochMilli(since))
                .durationUntil(DynamicInstant.platformTimeWithSecondsPrecision())
            val hours = d.toIntHours()
            val m = d.minutesPart.format().concat(DynamicString.constant("m"))
            val live = DynamicString.onCondition(hours.gt(0))
                .use(hours.format().concat(DynamicString.constant("h ")).concat(m))
                .elseUse(m)
            return Text.Builder()
                .setText(TypeBuilders.StringProp.Builder(now).setDynamicValue(live).build())
                .setLayoutConstraintsForDynamicText(
                    TypeBuilders.StringLayoutConstraint.Builder("00h 00m")
                        .setAlignment(LayoutElementBuilders.TEXT_ALIGN_START).build(),
                )
        }

        /** "2:10" wordt "2h 10m", "0:04" wordt "4m", zoals de watchface. */
        fun elapsed(s: String?): String {
            val m = Regex("""^(\d+):(\d\d)$""").find(s ?: "") ?: return s ?: "--"
            val h = m.groupValues[1].toInt()
            val min = m.groupValues[2].toInt()
            return if (h == 0) "${min}m" else "${h}h ${min}m"
        }
    }
}
