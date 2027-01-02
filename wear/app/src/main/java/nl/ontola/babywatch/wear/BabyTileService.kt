package nl.ontola.babywatch.wear

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.concurrent.futures.SuspendToFutureAdapter
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.EventBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import uniffi.babywatch_core.WatchButton
import java.io.ByteArrayOutputStream

/**
 * Tegel voor wie een eigen wijzerplaat houdt: opzij vegen en je ziet hetzelfde
 * als op de Babywatch-wijzerplaat. Het camerabeeld vult het scherm, onderin
 * staan de drie ronde knoppen; een tik logt. Tik op het beeld voor live.
 * Bovenaan staat altijd hoe oud het beeld is, of dat er een nieuw laadt.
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

    /**
     * De tegel komt in beeld. Het systeem vraagt dan niet vanzelf een nieuwe
     * tegel, dus zonder dit bleef het beeld van de vorige keer staan.
     */
    @Deprecated("Oudere horloges melden het openen alleen zo")
    override fun onTileEnterEvent(requestParams: EventBuilders.TileEnterEvent) {
        scope.launch { entered(applicationContext) }
    }

    /** Hetzelfde op nieuwere horloges, soms later en met meer meldingen tegelijk. */
    override fun onRecentInteractionEventsAsync(
        events: List<EventBuilders.TileInteractionEvent>,
    ): ListenableFuture<Void> = CallbackToFutureAdapter.getFuture { done ->
        val last = events.maxByOrNull { it.timestamp }
        val open = last?.eventType == EventBuilders.TileInteractionEvent.ENTER
        scope.launch {
            try {
                // Zo lang blijft de dienst bestaan; het systeem geeft 10 seconden.
                if (open) withTimeoutOrNull(9_000) { entered(applicationContext)?.join() }
            } finally {
                done.set(null)
            }
        }
        "tegel geopend"
    }

    private suspend fun tile(requestParams: RequestBuilders.TileRequest): TileBuilders.Tile {
        val ctx = applicationContext
        // Tik op een knop: meteen de nieuwe stand tekenen, met wat er al op het
        // horloge staat. Niet wachten op opslaan, telefoon of camera.
        val clicked = requestParams.currentState.lastClickableId
        val tapped = runCatching { WatchButton.valueOf(clicked) }.getOrNull()
        val fetch = if (tapped == null) refreshCamera(ctx) else null
        if (tapped != null) {
            LogReceiver.tapFromTile(ctx, tapped)
        } else {
            SyncReceiver.ifStale(ctx, "tegel", 5 * 60_000L)
        }
        val faces = tapped?.let { Core.quickFaces(ctx) } ?: Core.faces(ctx)
        // Een snelle camera hoeft geen "laden" te laten zien. Anders staat het
        // oude beeld er meteen, en tekent de tegel opnieuw als het nieuwe er is.
        fetch?.let { withTimeoutOrNull(600) { it.join() } }
        val frame = CameraComplicationService.newestSaved(ctx)
        val camera = TileCamera(
            configured = ConfigStore.of(ctx).hasCamera,
            at = frame?.lastModified(),
            loadingSince = loadingSince,
            error = CameraComplicationService.lastError,
        )
        return TileBuilders.Tile.Builder()
            .setResourcesVersion(version(frame))
            // Het systeem ververst pas als de tegel (bijna) in beeld is. Korter dan
            // een minuut mag niet; langer, en je ziet bij openen een oud beeld.
            .setFreshnessIntervalMillis(60_000)
            .setTileTimeline(
                TimelineBuilders.Timeline.fromLayoutElement(
                    TileLayout(packageName, requestParams.deviceConfiguration).layout(faces, camera),
                ),
            )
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
        encoded(applicationContext, old = requestParams.version.endsWith(OLD))?.let { (bytes, w, h) ->
            b.addIdToImageMapping(
                TileLayout.CAMERA,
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

    /** Verandert als het beeld verandert, of als het te oud wordt. */
    private fun version(frame: java.io.File?): String {
        val at = frame?.lastModified() ?: 0
        return "v3-$at" + if (Freshness.isOld(at)) OLD else ""
    }

    companion object {
        private const val OLD = "-oud"
        private val ICONS = mapOf(
            "bottle" to R.drawable.ic_bottle,
            "moon" to R.drawable.ic_moon,
            "sun" to R.drawable.ic_sun,
            "diaper" to R.drawable.ic_diaper,
        )

        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        @Volatile private var fetching: Job? = null
        @Volatile private var fetchedAt = 0L
        @Volatile private var loadingSince: Long? = null

        /**
         * Eén ophaalpoging tegelijk en hooguit ongeveer één per minuut, zodat vaak
         * opzij vegen de batterij niet leeg trekt. Lukt het, dan tekenen
         * wijzerplaat en tegel het nieuwe beeld.
         */
        @Synchronized
        private fun fetchJob(ctx: Context): Job? {
            fetching?.takeIf { it.isActive }?.let { return it }
            if (System.currentTimeMillis() - fetchedAt < 50_000) return null
            fetchedAt = System.currentTimeMillis()
            loadingSince = fetchedAt
            val app = ctx.applicationContext
            // Zolang dit loopt mag het proces niet stoppen.
            Core.drawing.incrementAndGet()
            return scope.launch {
                try {
                    val ok = try {
                        CameraComplicationService.snapshot(app) != null
                    } finally {
                        loadingSince = null
                    }
                    // Ook als het mislukt opnieuw tekenen: "laden" klopt dan niet meer.
                    if (ok) CameraComplicationService.requestUpdate(app) else requestUpdate(app)
                } finally {
                    Core.drawing.decrementAndGet()
                }
            }.also { fetching = it }
        }

        /**
         * Haalt een vers beeld op als het bewaarde ouder is dan bijna een minuut en het
         * scherm aan staat. Geeft null als dat niet hoeft of net al geprobeerd is.
         */
        private fun refreshCamera(ctx: Context): Job? {
            val saved = CameraComplicationService.newestSaved(ctx)
            val old = saved == null || System.currentTimeMillis() - saved.lastModified() > 50_000
            val screenOn = ctx.getSystemService(android.os.PowerManager::class.java)?.isInteractive ?: false
            return if (old && screenOn && ConfigStore.of(ctx).hasCamera) fetchJob(ctx) else null
        }

        /** Begint met ophalen als dat nodig is, en laat de tegel dat meteen zien. */
        private fun entered(ctx: Context): Job? = refreshCamera(ctx)?.also { requestUpdate(ctx) }

        /** JPEG voor de tegel van het nieuwste beeld op schijf; donkerder als het oud is. */
        private fun encoded(ctx: Context, old: Boolean): Triple<ByteArray, Int, Int>? {
            val f = CameraComplicationService.newestSaved(ctx) ?: return null
            val bmp = BitmapFactory.decodeFile(f.path) ?: return null
            val size = CameraComplicationService.SIZE
            val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val c = Canvas(out)
            c.drawBitmap(bmp, null, Rect(0, 0, size, size), Paint(Paint.FILTER_BITMAP_FLAG))
            if (old) c.drawColor(Freshness.SHADE)
            val jpeg = ByteArrayOutputStream()
            out.compress(Bitmap.CompressFormat.JPEG, 80, jpeg)
            return Triple(jpeg.toByteArray(), size, size)
        }

        fun requestUpdate(context: Context) {
            runCatching { TileService.getUpdater(context).requestUpdate(BabyTileService::class.java) }
        }
    }
}
