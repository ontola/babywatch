package nl.ontola.babywatch.wear

import android.content.Context
import android.util.Log
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import org.json.JSONObject
import uniffi.atomic_kotlin.AtomicNode
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchCore
import uniffi.babywatch_core.WatchDashboard
import uniffi.babywatch_core.WatchFace
import uniffi.babywatch_core.WatchLevel
import uniffi.babywatch_core.setUtcOffsetMinutes
import uniffi.babywatch_core.sleepTapIgnored

/** Configuratie die de telefoon via de Data Layer stuurt. De secret staat versleuteld. */
class ConfigStore private constructor(context: Context) {
    companion object {
        @Volatile private var instance: ConfigStore? = null

        /** Eén keer openen: de Keystore is traag en een tik mag niet haperen. */
        fun of(context: Context): ConfigStore =
            instance ?: synchronized(this) {
                instance ?: ConfigStore(context.applicationContext).also { instance = it }
            }
    }

    private val prefs = EncryptedSharedPreferences.create(
        context,
        "babywatch",
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
    )

    var configJson: String?
        get() = prefs.getString("config", null)
        set(v) = prefs.edit().putString("config", v).apply()

    var secret: String?
        get() = prefs.getString("secret", null)
        set(v) = prefs.edit().putString("secret", v).apply()

    var birthMs: Long?
        get() = prefs.getLong("birthMs", -1).takeIf { it >= 0 }
        set(v) = prefs.edit().putLong("birthMs", v ?: -1).apply()

    /** JPEG van de hoofdcamera: Reolink direct (met gastaccount) of via HA. */
    var snapUrl: String?
        get() = prefs.getString("snapUrl", null)?.takeIf { it.isNotEmpty() } ?: legacySnapUrl
        set(v) = prefs.edit().putString("snapUrl", v).apply()

    /** Authorization-header voor [snapUrl], alleen bij HA. */
    var snapAuth: String?
        get() = prefs.getString("snapAuth", null)?.takeIf { it.isNotEmpty() }
            ?: legacySnapUrl?.let { "Bearer $haToken" }
        set(v) = prefs.edit().putString("snapAuth", v).apply()

    /**
     * Koppeling van een oudere telefoonversie: alleen HA-adres, token en
     * camera-entity, nog geen snapUrl. Dan de HA-camera-proxy, zodat de
     * watchface niet leeg blijft tot de telefoon opnieuw koppelt.
     */
    private val legacySnapUrl: String?
        get() {
            if (!prefs.getString("snapUrl", null).isNullOrEmpty()) return null
            val ha = haUrl?.trimEnd('/')?.takeIf { it.isNotEmpty() } ?: return null
            val entity = cameraEntity?.takeIf { it.isNotEmpty() } ?: return null
            if (haToken.isNullOrEmpty()) return null
            return "$ha/api/camera_proxy/$entity"
        }

    /** SHA-256 van het eigen certificaat van de camera, als [snapUrl] https is. */
    var snapPin: String?
        get() = prefs.getString("snapPin", null)?.takeIf { it.isNotEmpty() }
        set(v) = prefs.edit().putString("snapPin", v).apply()

    /** Direct live-adres (RTSP van de Reolink); leeg bij een HA-camera. */
    var liveUrl: String?
        get() = prefs.getString("liveUrl", null)?.takeIf { it.isNotEmpty() }
        set(v) = prefs.edit().putString("liveUrl", v).apply()

    var haUrl: String?
        get() = prefs.getString("haUrl", null)
        set(v) = prefs.edit().putString("haUrl", v).apply()

    var haToken: String?
        get() = prefs.getString("haToken", null)
        set(v) = prefs.edit().putString("haToken", v).apply()

    var cameraEntity: String?
        get() = prefs.getString("cameraEntity", null)
        set(v) = prefs.edit().putString("cameraEntity", v).apply()

    /** Huilsensor van de Reolink in Home Assistant, als die er is. */
    var cryEntity: String?
        get() = prefs.getString("cryEntity", null)?.takeIf { it.isNotEmpty() }
        set(v) = prefs.edit().putString("cryEntity", v).apply()

    /** Uitsnede als fracties: x, y, breedte, hoogte. */
    var crop: FloatArray
        get() = prefs.getString("crop", null)?.split(",")?.mapNotNull { it.toFloatOrNull() }
            ?.takeIf { it.size == 4 }?.toFloatArray() ?: floatArrayOf(0f, 0f, 1f, 1f)
        set(v) = prefs.edit().putString("crop", v.joinToString(",")).apply()

    val hasHa: Boolean
        get() = !haUrl.isNullOrEmpty() && !haToken.isNullOrEmpty()

    val hasCamera: Boolean
        get() = !snapUrl.isNullOrEmpty()

    val isSetUp: Boolean get() = !configJson.isNullOrEmpty() && !secret.isNullOrEmpty()
}

/**
 * Eén gedeelde Atomic-node en babykern voor het hele horloge-proces. De node
 * (lokale store, agent, Iroh, peers) komt uit atomic_kotlin; de babylogica
 * draait in de Rust-kern op diezelfde node.
 *
 * Batterij: Iroh draait niet de hele tijd. Een open Iroh-verbinding houdt het
 * horloge wakker (keepalive elke 10 s, relay, opnieuw bellen). Lezen en tikken
 * gaan op de lokale store; syncen gebeurt in korte sessies ([sync]): na een tik,
 * als de telefoon een seintje stuurt, als de app of tegel open gaat, en als
 * vangnet eens per half uur. atomic_lib kan Iroh niet stoppen, daarom stopt
 * het proces zelf als er niets meer open staat ([stopIfIdle]).
 */
object Core {
    private const val TAG = "BabywatchCore"
    private val lock = Mutex()
    private var node: AtomicNode? = null
    private var core: WatchCore? = null
    private var lastRefresh = 0L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Langer wachten we niet op de kern; dan eerst de bewaarde stand tekenen. */
    private const val DRAW_WAIT_MS = 1_500L

    /** Zo lang tekent een tik van dit proces zonder op de kern te wachten. */
    private const val PENDING_MS = 60_000L

    /** Tikken die nog worden opgeslagen: knop en moment. De knop toont ze al. */
    private val pending = java.util.concurrent.ConcurrentHashMap<WatchButton, Long>()

    /**
     * Een tik staat eerst op schijf en dan pas op het scherm. Het proces kan op
     * elk moment stoppen (door [stopIfIdle] of door Android); alleen in het
     * geheugen raakte de tik dan kwijt, terwijl de wijzerplaat gewoon bleef
     * doortellen. [drainTaps] haalt hem er pas af als hij in de store staat.
     */
    fun queueTap(context: Context, button: WatchButton, at: Long = System.currentTimeMillis()) {
        synchronized(pending) {
            saveTaps(context, queuedTaps(context) + (button to at))
            pending[button] = at
        }
    }

    private fun queuedTaps(context: Context): List<Pair<WatchButton, Long>> =
        prefs(context).getString("taps", "").orEmpty().split(";").mapNotNull { s ->
            val name = s.substringBefore(":")
            val at = s.substringAfter(":", "").toLongOrNull() ?: return@mapNotNull null
            WatchButton.entries.firstOrNull { it.name == name }?.let { it to at }
        }

    private fun encodeTaps(taps: List<Pair<WatchButton, Long>>) =
        taps.joinToString(";") { (b, at) -> "${b.name}:$at" }

    /** Meteen naar schijf (commit, niet apply): het proces kan hierna stoppen. */
    private fun saveTaps(context: Context, taps: List<Pair<WatchButton, Long>>) {
        prefs(context).edit().putString("taps", encodeTaps(taps)).commit()
    }

    /**
     * De stand om te tekenen, zonder lang te wachten. De kern is soms seconden
     * bezet (starten, of een sync die de telefoon belt). Na een tik tekenen we
     * daarom meteen de bewaarde stand met de tik erin; anders wachten we kort
     * op de kern en tekenen we opnieuw als die later iets anders zegt.
     */
    suspend fun faces(context: Context): List<WatchFace> {
        val quick = quickFaces(context) ?: return dashboard(context)?.faces.orEmpty()
        val now = System.currentTimeMillis()
        if (pending.values.any { now - it < PENDING_MS }) return quick
        val job = scope.async { runCatching { dashboard(context) }.getOrNull()?.faces }
        withTimeoutOrNull(DRAW_WAIT_MS) { job.join() }
        if (job.isCompleted) return job.await() ?: quick
        scope.launch {
            val late = job.await() ?: return@launch
            if (late.map { it.icon to it.sinceMs } != quick.map { it.icon to it.sinceMs }) redraw(context)
        }
        return quick
    }

    /**
     * De bewaarde stand met de wachtende tikken erin; null als er nog niets
     * bewaard is. Opent de store niet, dus ook snel in een net gestart proces.
     */
    fun quickFaces(context: Context): List<WatchFace>? = synchronized(pending) {
        val faces = savedFaces(context)?.toMutableList() ?: return null
        var ownSleepTap = prefs(context).getLong("sleepTap", -1L).takeIf { it >= 0 }
        for ((button, at) in queuedTaps(context)) {
            val i = faces.indexOfFirst { it.button == button }
            if (i < 0) continue
            val since = faces[i].sinceMs
            // Staat al in de stand, alleen nog niet van de lijst.
            if (since == at) continue
            if (button == WatchButton.SLEEP) {
                // Zelfde regel als bij het opslaan: meldde de andere ouder dit
                // net al, dan verandert er niets.
                val ignored = since != null && sleepTapIgnored(since, ownSleepTap, at)
                ownSleepTap = at
                if (ignored) continue
            }
            faces[i] = SmartButtonComplication.optimistic(button, faces[i], at)
        }
        faces
    }

    /** Op schijf, want het proces stopt na elke sync. */
    private fun encodeFaces(faces: List<WatchFace>): String =
        org.json.JSONArray(
            faces.map { f ->
                JSONObject()
                    .put("button", f.button.name)
                    .put("icon", f.icon)
                    .put("description", f.description)
                    .put("since", f.sinceMs ?: -1L)
                    .put("score", f.needScore)
                    .put("level", f.needLevel.name)
            },
        ).toString()

    private fun savedFaces(context: Context): List<WatchFace>? = runCatching {
        val arr = org.json.JSONArray(prefs(context).getString("faces", null) ?: return null)
        (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            val since = o.getLong("since").takeIf { it >= 0 }
            WatchFace(
                button = WatchButton.valueOf(o.getString("button")),
                icon = o.getString("icon"),
                elapsed = since?.let {
                    val min = (System.currentTimeMillis() - it).coerceAtLeast(0) / 60_000
                    "%d:%02d".format(java.util.Locale.ROOT, min / 60, min % 60)
                } ?: "--",
                description = o.getString("description"),
                sinceMs = since,
                needScore = o.getDouble("score"),
                needLevel = WatchLevel.valueOf(o.getString("level")),
            )
        }
    }.getOrNull()

    /** Nieuwe stand: wijzerplaat en tegel opnieuw tekenen. */
    fun redraw(context: Context) {
        SmartButtonComplication.requestUpdateAll(context)
        BabyTileService.requestUpdate(context)
    }

    /** Laatste fout bij starten of syncen, voor op het scherm. */
    @Volatile var lastError: String? = null
        private set

    /** Laatste moment dat de telefoon live verbonden was (0 = nog nooit). */
    @Volatile var lastConnectedAt = 0L
        private set

    /** Node-ID's van de telefoon(s) uit de koppeling. */
    @Volatile private var phoneIds: List<String> = emptyList()

    /** Laatste geslaagde sync met de telefoon (0 = nog nooit), uit atomic_lib zelf. */
    @Volatile var lastSyncedAt = 0L
        private set

    /** Waarom de laatste poging om de telefoon te bellen mislukte (null = gelukt). */
    @Volatile var dialError: String? = null
        private set

    /** Laatste keer dat we de telefoon zelf (geforceerd) hebben gebeld. */
    private var lastDial = 0L

    /** Draait Iroh in dit proces? Eenmaal gestart blijft het aan tot het proces stopt. */
    @Volatile var peerRunning = false
        private set

    /** Sync-sessies en verzoeken die nog bezig zijn; dan niet stoppen. */
    val busy = java.util.concurrent.atomic.AtomicInteger(0)

    /** Tegels die nu getekend worden; dan niet stoppen. Los van [busy]: tekenen
     *  mag een seintje van de telefoon niet tegenhouden. */
    val drawing = java.util.concurrent.atomic.AtomicInteger(0)

    /** Schermen van de app die open staan; dan blijft Iroh live. */
    val visible = java.util.concurrent.atomic.AtomicInteger(0)

    /** Meeluisteren loopt (ListenService); dat gaat over Iroh. */
    @Volatile var listening = false

    /** Na de laatste sessie nog zo lang wachten voor het proces stopt. */
    private const val IDLE_TAIL_MS = 4_000L

    /** Langer mag een sync-sessie niet duren: Android geeft een broadcast 60 s. */
    const val SESSION_MAX_MS = 50_000L

    /** Minstens zo lang tussen twee keer het proces stoppen. */
    private const val MIN_STOP_GAP_MS = 3 * 60_000L

    /** Geen netwerk gehad: na zo lang mag het vangnet opnieuw. */
    private const val NO_NETWORK_RETRY_MS = 10 * 60_000L

    /** Nog bezig: na zo lang opnieuw proberen te stoppen. */
    private const val STOP_RETRY_MS = 20_000L

    /** Vangnet: zonder seintje van de telefoon toch zo vaak syncen. */
    const val SAFETY_SYNC_MS = 30 * 60_000L

    private fun prefs(context: Context) =
        context.getSharedPreferences("babywatch_sync", Context.MODE_PRIVATE)

    /** Laatste keer dat een sync-sessie begon (bewaard: het proces stopt steeds). */
    fun lastSyncAttempt(context: Context): Long = prefs(context).getLong("attempt", 0L)

    /** Laatste keer dat een sync-sessie klaar was. */
    fun lastSessionEnd(context: Context): Long = prefs(context).getLong("end", 0L)

    /** Laatste geslaagde sync, ook na een herstart van het proces. */
    fun loadLastSynced(context: Context) {
        val saved = prefs(context).getLong("synced", 0L)
        if (saved > lastSyncedAt) lastSyncedAt = saved
    }

    /** Aantal live verbonden telefoons. Andere apparaten tellen niet mee. */
    fun livePeers(): Int {
        val n = node ?: return 0
        val ids = phoneIds
        val peers = runCatching { n.peers() }.getOrDefault(emptyList())
        val phones = peers.filter { p -> ids.any { sameNode(it, p.nodeId) } }
        val live = phones.count { it.live }
        val synced = phones.mapNotNull { it.lastSyncedMs }.maxOrNull() ?: 0L
        if (synced > lastSyncedAt) lastSyncedAt = synced
        if (live > 0) {
            lastConnectedAt = System.currentTimeMillis()
            // Een live verbinding houdt alles bij: dat telt als gesynct.
            lastSyncedAt = lastConnectedAt
        }
        return live
    }

    private fun sameNode(a: String, b: String) =
        a.removePrefix("did:ad:node:").equals(b.removePrefix("did:ad:node:"), ignoreCase = true)

    /**
     * Geen live verbinding met de telefoon: zelf bellen, buiten de backoff van
     * atomic_lib om (die loopt op tot 15 minuten). Iroh vindt de telefoon op
     * node-ID via relay en discovery, ook als zijn adres veranderd is.
     */
    private suspend fun dialPhones(n: AtomicNode) {
        val now = System.currentTimeMillis()
        if (now - lastDial < 20_000) return
        lastDial = now
        if (phoneIds.isEmpty()) dialError = "Geen telefoon in de koppeling"
        for (id in phoneIds) {
            // Met het scherm uit komt de wifi langzaam op gang; 10 s was te kort.
            val r = withTimeoutOrNull(20_000) { runCatching { n.pair(id) } }
            when {
                r == null -> {
                    dialError = "Telefoon antwoordt niet"
                    Log.w(TAG, "telefoon ${id.take(12)} niet bereikbaar (timeout)")
                }
                r.isFailure -> {
                    dialError = r.exceptionOrNull()?.message ?: "Telefoon niet bereikbaar"
                    Log.w(TAG, "telefoon ${id.take(12)} niet bereikbaar: $dialError")
                }
                else -> {
                    dialError = null
                    Log.i(TAG, "telefoon ${id.take(12)} gesynct: ${r.getOrNull()?.imported} binnen")
                }
            }
        }
    }

    /** Laat de telefoon weten wie dit horloge is en hoe de sync ervoor staat. */
    private var lastReport = ""
    private fun report(context: Context) {
        val id = node?.nodeId() ?: return
        val live = livePeers() > 0
        val err = lastError ?: dialError.takeIf { !live }
        val key = "$id|$live|${lastSyncedAt / 60_000}|$err"
        if (key == lastReport) return
        lastReport = key
        runCatching {
            val req = com.google.android.gms.wearable.PutDataMapRequest.create(STATUS_PATH).apply {
                dataMap.putString("nodeId", id)
                dataMap.putBoolean("live", live)
                dataMap.putLong("lastSyncedAt", lastSyncedAt)
                dataMap.putString("error", err ?: "")
                dataMap.putLong("at", System.currentTimeMillis())
            }.asPutDataRequest()
            com.google.android.gms.wearable.Wearable.getDataClient(context).putDataItem(req)
        }.onFailure { Log.w(TAG, "status naar telefoon mislukt", it) }
    }

    const val STATUS_PATH = "/babywatch/watch"

    /**
     * De telefoon vragen om bereikbaar te zijn: Android kan de app daar gestopt
     * hebben. Gaat via Bluetooth en kost bijna niets.
     */
    private suspend fun wakePhone(context: Context) = withContext(Dispatchers.IO) {
        runCatching {
            val wearable = com.google.android.gms.wearable.Wearable.getMessageClient(context)
            val nodes = com.google.android.gms.tasks.Tasks.await(
                com.google.android.gms.wearable.Wearable.getNodeClient(context).connectedNodes,
                3, java.util.concurrent.TimeUnit.SECONDS,
            )
            for (n in nodes) wearable.sendMessage(n.id, WAKE_PATH, ByteArray(0))
        }.onFailure { Log.w(TAG, "telefoon wekken mislukt", it) }
    }

    private const val WAKE_PATH = "/babywatch/wake"

    /** Nieuwe koppeling van de telefoon: de kern opnieuw opbouwen. De node blijft open. */
    fun reset(context: Context) {
        core = null
        prefs(context).edit().remove("faces").commit()
        lastRefresh = 0L
    }

    /** Eén node per proces: store en Iroh blijven open zodra ze gestart zijn. */
    private suspend fun node(context: Context, store: ConfigStore): AtomicNode {
        node?.let { return it }
        val dataDir = context.filesDir.resolve("atomic").absolutePath
        Log.i(TAG, "Atomic-node openen in $dataDir")
        val n = AtomicNode.open(dataDir)
        n.signIn(store.secret!!)
        node = n
        return n
    }

    /** Iroh starten (eens per proces) en de telefoon(s) als bekende peer zetten. */
    private suspend fun startPeer(n: AtomicNode) {
        if (peerRunning) return
        Log.i(TAG, "Iroh starten")
        n.startPeer("Horloge")
        peerRunning = true
        for (id in phoneIds) runCatching { n.addPeer(id) }
    }

    private suspend fun get(context: Context): WatchCore? {
        // Events komen op de pagina van hun lokale dag.
        setUtcOffsetMinutes(java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60_000)
        core?.let { return it }
        val store = withContext(Dispatchers.IO) { ConfigStore.of(context) }
        if (!store.isSetUp) return null
        return runCatching {
            val n = node(context, store)
            val config = JSONObject(store.configJson!!)
            // Dezelfde agent als de telefoon (ook na opnieuw koppelen), en de drive van het gezin.
            n.signIn(store.secret!!)
            n.setActiveDrive(config.getString("drive"))
            // Het node-ID van de telefoon: Iroh belt hem zelf zodra hij bereikbaar is.
            val peers = config.optJSONArray("peers")
            phoneIds = (0 until (peers?.length() ?: 0)).map { peers!!.getString(it) }
            for (id in phoneIds) n.addPeer(id)
            lastDial = 0L
            loadLastSynced(context)
            WatchCore.create(n, store.configJson!!, store.birthMs)
        }.onSuccess {
            core = it
            lastRefresh = System.currentTimeMillis()
            lastError = null
            Log.i(TAG, "kern draait: telefoon ${phoneIds.map { p -> p.take(12) }}, ${it.eventCount()} events")
        }.onFailure {
            lastError = it.message
            Log.e(TAG, "kern starten mislukt", it)
        }.getOrNull()
    }

    suspend fun dashboard(context: Context): WatchDashboard? {
        busy.incrementAndGet()
        try {
            return dashboardLocked(context)
        } finally {
            busy.decrementAndGet()
        }
    }

    private suspend fun dashboardLocked(context: Context): WatchDashboard? = lock.withLock {
        val c = get(context) ?: return null
        // Een tik van vóór een herstart alsnog opslaan en naar de telefoon sturen.
        if (drainTaps(context, c) > 0) SyncReceiver.send(context, "tik ingehaald")
        val now = System.currentTimeMillis()
        // Vaker als er nog niets binnen is, anders eens per minuut.
        val interval = if (c.eventCount() == 0u) 10_000 else 60_000
        if (now - lastRefresh > interval) {
            // Alleen de lokale store: wat de telefoon stuurt komt binnen in een
            // sync-sessie (of live, zolang die loopt).
            val changed = runCatching { c.refresh() }
                .onFailure { lastError = it.message; Log.w(TAG, "verversen mislukt", it) }
                .getOrDefault(false)
            lastRefresh = now
            // Nieuwe data via de sync: laat de watchface de knoppen opnieuw ophalen.
            if (changed) redraw(context)
        }
        c.dashboard(now).also {
            synchronized(pending) { prefs(context).edit().putString("faces", encodeFaces(it.faces)).apply() }
        }
    }

    /** De Atomic-node van het horloge met Iroh aan; null als het nog niet gekoppeld is. */
    suspend fun appNode(context: Context): AtomicNode? = lock.withLock {
        get(context) ?: return@withLock null
        node?.also { n -> runCatching { startPeer(n) }.onFailure { lastError = it.message } }
    }

    /** Een babyfoon van het gezin (log-entry kind=monitor onder de drive). */
    data class MonitorInfo(val node: String, val name: String)

    /**
     * De babyfoons die nu aan staan, nieuwste eerst. Zelfde regel als de
     * telefoon: per node-ID telt de laatste entry.
     */
    suspend fun activeMonitors(context: Context): List<MonitorInfo> {
        val n = appNode(context) ?: return emptyList()
        val drive = n.activeDrive() ?: return emptyList()
        val raw = runCatching { n.recentLogEntries(drive, 100u) }
            .onFailure { Log.w(TAG, "babyfoons lezen mislukt", it) }
            .getOrNull() ?: return emptyList()
        val own = n.nodeId()
        val latest = HashMap<String, Pair<Long, JSONObject>>()
        val arr = org.json.JSONArray(raw)
        for (i in 0 until arr.length()) {
            val e = arr.optJSONObject(i) ?: continue
            if (e.optString("kind") != "monitor") continue
            val id = e.optString("node").takeIf { it.isNotEmpty() } ?: continue
            val at = e.optLong("at", 0)
            if ((latest[id]?.first ?: -1) <= at) latest[id] = at to e
        }
        return latest.values
            .filter { (_, e) -> e.optBoolean("active") && (own == null || !sameNode(own, e.optString("node"))) }
            .sortedByDescending { it.first }
            .map { (_, e) -> MonitorInfo(e.getString("node"), e.optString("name").ifEmpty { "Babyfoon" }) }
    }

    /** Slaat de tikken uit [queueTap] op. Onwaar als er nog een tik wacht. */
    suspend fun storeTaps(context: Context): Boolean = lock.withLock {
        val c = get(context)
        if (c == null) {
            // Niet gekoppeld: er is geen baby om voor te loggen, dus niet bewaren.
            if (!ConfigStore.of(context).isSetUp) synchronized(pending) {
                saveTaps(context, emptyList())
                pending.clear()
            }
            return false
        }
        drainTaps(context, c)
        queuedTaps(context).isEmpty()
    }

    /** De andere ouder was net iets eerder: zeg wat er al gemeld is. */
    private suspend fun sayAlreadyReported(context: Context, c: WatchCore, at: Long) {
        val asleep = c.dashboard(at).faces.any { it.button == WatchButton.SLEEP && it.icon == "moon" }
        val text = if (asleep) R.string.already_asleep else R.string.already_awake
        val app = context.applicationContext
        android.os.Handler(android.os.Looper.getMainLooper()).post {
            android.widget.Toast.makeText(app, text, android.widget.Toast.LENGTH_SHORT).show()
        }
    }

    /** Aantal tikken dat nu in de store staat. Alleen aanroepen met [lock]. */
    private suspend fun drainTaps(context: Context, c: WatchCore): Int {
        var stored = 0
        for (tap in queuedTaps(context)) {
            val (button, at) = tap
            // Wel opgeslagen maar gestopt vóór hij van de lijst was: niet dubbel loggen.
            val known = c.dashboard(at).faces.any { it.button == button && it.sinceMs == at }
            if (!known) {
                val last = prefs(context).getLong("sleepTap", -1L).takeIf { it >= 0 }
                val r = runCatching { c.press(button, at, last) }
                if (r.isFailure) {
                    // Blijft op de lijst staan: de volgende sync of verversing probeert het weer.
                    lastError = r.exceptionOrNull()?.message
                    Log.e(TAG, "loggen mislukt, tik blijft bewaard", r.exceptionOrNull())
                    break
                }
                if (r.getOrNull() == false) {
                    Log.i(TAG, "tik genegeerd: een ander toestel meldde dit net al")
                    sayAlreadyReported(context, c, at)
                }
            }
            // Alles in één keer: van de lijst, en de stand waar de tik in zit.
            // Anders sprong de tegel heel even terug naar de oude tijd.
            val faces = encodeFaces(c.dashboard(System.currentTimeMillis()).faces)
            synchronized(pending) {
                prefs(context).edit().apply {
                    putString("taps", encodeTaps(queuedTaps(context) - tap))
                    putString("faces", faces)
                    if (button == WatchButton.SLEEP) putLong("sleepTap", at)
                }.commit()
                pending.remove(button, at)
            }
            stored++
            Log.i(TAG, "tik opgeslagen: $button, ${System.currentTimeMillis() - at} ms na de tik")
        }
        return stored
    }

    /**
     * Wacht even op een netwerk dat deze app mag gebruiken. Android geeft er
     * geen als het de app blokkeert, ook al is de wifi zelf verbonden.
     */
    private suspend fun awaitNetwork(context: Context): Boolean {
        val cm = context.getSystemService(android.net.ConnectivityManager::class.java)
        return withTimeoutOrNull(5_000) {
            while (cm.activeNetwork == null) kotlinx.coroutines.delay(250)
            true
        } ?: false
    }

    /**
     * Een korte sync-sessie: Iroh starten, de telefoon bellen (die synct dan in
     * beide richtingen) en de lokale stand opnieuw lezen. Daarna [stopIfIdle].
     */
    suspend fun sync(context: Context, why: String) {
        busy.incrementAndGet()
        val started = System.currentTimeMillis()
        prefs(context).edit().putLong("attempt", started).commit()
        // Zonder wakelock valt de processor met het scherm uit stil tijdens het bellen.
        val awake = context.getSystemService(android.os.PowerManager::class.java)
            .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "babywatch:sync")
        awake.setReferenceCounted(false)
        awake.acquire(SESSION_MAX_MS)
        try {
            lock.withLock {
                val c = get(context) ?: return@withLock
                val n = node ?: return@withLock
                // Net nog gesynct en live verbonden: dan loopt alles al mee.
                val tap = why.startsWith("tik")
                if (!tap && peerRunning && livePeers() > 0 &&
                    started - lastSessionEnd(context) < 10_000
                ) return@withLock
                val before = c.eventCount()
                val stored = drainTaps(context, c)
                // In de diepe slaapstand krijgt de app geen netwerk. Dan niet een
                // minuut voor niets bellen: tikken blijven staan en gaan mee zodra
                // het horloge weer gebruikt wordt.
                if (!awaitNetwork(context)) {
                    // Eerder overdoen dan het vangnet, maar niet elke 5 minuten
                    // (zo vaak vraagt de wijzerplaat om nieuwe standen).
                    prefs(context).edit().putLong("attempt", started - SAFETY_SYNC_MS + NO_NETWORK_RETRY_MS).commit()
                    if (stored > 0) redraw(context)
                    Log.i(TAG, "sync ($why): geen netwerk, overgeslagen")
                    return@withLock
                }
                wakePhone(context)
                runCatching { withTimeoutOrNull(15_000) { startPeer(n) } }
                    .onFailure { lastError = it.message; Log.w(TAG, "Iroh starten mislukt", it) }
                // Na een tik altijd zelf bellen: een verbinding die al weg is telt
                // nog tot 35 s als live, en dan komt de tik niet aan.
                if (tap || livePeers() == 0) {
                    lastDial = 0L
                    dialPhones(n)
                    // De telefoon was misschien net wakker: nog één keer, als
                    // er in deze sessie tijd voor is.
                    if (dialError != null && System.currentTimeMillis() - started < 26_000) {
                        kotlinx.coroutines.delay(2_000)
                        lastDial = 0L
                        dialPhones(n)
                    }
                }
                val changed = runCatching { c.refresh() }
                    .onFailure { Log.w(TAG, "verversen mislukt", it) }
                    .getOrDefault(false)
                lastRefresh = System.currentTimeMillis()
                val after = c.eventCount()
                val live = livePeers()
                prefs(context).edit().putLong("synced", lastSyncedAt).commit()
                report(context)
                if (changed || stored > 0) redraw(context)
                Log.i(TAG, "sync ($why): $live live, ${after.toInt() - before.toInt()} nieuw, ${System.currentTimeMillis() - started} ms")
            }
        } finally {
            awake.release()
            busy.decrementAndGet()
            prefs(context).edit().putLong("end", System.currentTimeMillis()).commit()
        }
    }

    /** Oude naam: na een tik meteen syncen. */
    suspend fun push(context: Context) = sync(context, "tik")

    private var stopRetry: kotlinx.coroutines.Job? = null

    /**
     * Stoppen kan nu niet: straks nog eens proberen. Zonder dit bleef Iroh
     * soms aan tot de volgende sync, tot een half uur later.
     */
    private fun stopLater(context: Context, waitMs: Long) = synchronized(this) {
        if (stopRetry?.isActive == true) return@synchronized
        stopRetry = scope.launch {
            kotlinx.coroutines.delay(waitMs)
            synchronized(this@Core) { stopRetry = null }
            stopIfIdle(context.applicationContext)
        }
    }

    /**
     * Staat er niets meer open, dan het proces stoppen: dat is de enige manier
     * om Iroh (relay, keepalives, opnieuw bellen) uit te zetten. Android start
     * het proces vanzelf weer bij de volgende tik, complicatie of tegel.
     */
    suspend fun stopIfIdle(context: Context) {
        kotlinx.coroutines.delay(IDLE_TAIL_MS)
        if (!peerRunning) return
        val quiet = System.currentTimeMillis() - lastSessionEnd(context) >= IDLE_TAIL_MS - 500
        // Een open scherm en meeluisteren vragen hier zelf weer om als ze dichtgaan.
        if (visible.get() > 0 || listening) return
        if (busy.get() > 0 || drawing.get() > 0 || !quiet || queuedTaps(context).isNotEmpty()) {
            stopLater(context, STOP_RETRY_MS)
            return
        }
        // Nooit in een lus stoppen en opnieuw starten: elke start laadt de
        // Rust-bibliotheek en de store. Kort geleden al gestopt: laten staan.
        val now = System.currentTimeMillis()
        val lastStop = prefs(context).getLong("stopped", 0L)
        if (now - lastStop in 0 until MIN_STOP_GAP_MS) {
            Log.i(TAG, "nog niet stoppen: ${(now - lastStop) / 1000} s geleden ook al")
            stopLater(context, lastStop + MIN_STOP_GAP_MS - now)
            return
        }
        prefs(context).edit().putLong("stopped", now).commit()
        Log.i(TAG, "niets meer open: proces stoppen zodat Iroh niet wakker houdt")
        android.os.Process.killProcess(android.os.Process.myPid())
    }
}
