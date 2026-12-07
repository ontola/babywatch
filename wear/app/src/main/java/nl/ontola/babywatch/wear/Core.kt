package nl.ontola.babywatch.wear

import android.content.Context
import android.util.Log
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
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
import uniffi.babywatch_core.setUtcOffsetMinutes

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
 * draait in de Rust-kern op diezelfde node. Hooguit eens per minuut opnieuw lezen.
 */
object Core {
    private const val TAG = "BabywatchCore"
    private val lock = Mutex()
    private var node: AtomicNode? = null
    private var core: WatchCore? = null
    private var lastRefresh = 0L

    /** Laatst getekende stand, voor een directe (optimistische) tik. */
    @Volatile var cached: WatchDashboard? = null
        private set

    /** Tikken die nog worden opgeslagen: knop en moment. De knop toont ze al. */
    val pending = java.util.concurrent.ConcurrentHashMap<WatchButton, Long>()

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
            val r = withTimeoutOrNull(10_000) { runCatching { n.pair(id) } }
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

    /** Nieuwe koppeling van de telefoon: de kern opnieuw opbouwen. De node blijft open. */
    fun reset() {
        core = null
        lastRefresh = 0L
    }

    /** Eén node per proces: store en Iroh blijven open zodra ze gestart zijn. */
    private suspend fun node(context: Context, store: ConfigStore): AtomicNode {
        node?.let { return it }
        val dataDir = context.filesDir.resolve("atomic").absolutePath
        Log.i(TAG, "Atomic-node openen in $dataDir")
        val n = AtomicNode.open(dataDir)
        n.signIn(store.secret!!)
        n.startPeer("Horloge")
        node = n
        return n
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
            if (livePeers() == 0) dialPhones(n)
            WatchCore.create(n, store.configJson!!, store.birthMs)
        }.onSuccess {
            core = it
            lastRefresh = System.currentTimeMillis()
            lastError = null
            Log.i(TAG, "kern draait: node ${node?.nodeId()?.take(12)}, telefoon ${phoneIds.map { p -> p.take(12) }}, ${livePeers()} live, ${it.eventCount()} events")
            report(context)
        }.onFailure {
            lastError = it.message
            Log.e(TAG, "kern starten mislukt", it)
        }.getOrNull()
    }

    suspend fun dashboard(context: Context): WatchDashboard? = lock.withLock {
        val c = get(context) ?: return null
        val now = System.currentTimeMillis()
        // Vaker als er nog niets binnen is, anders eens per minuut.
        val interval = if (c.eventCount() == 0u) 10_000 else 60_000
        if (now - lastRefresh > interval) {
            val before = c.eventCount()
            runCatching {
                // Geen live verbinding: de telefoon zelf bellen, dan opnieuw lezen.
                node?.let { n -> if (livePeers() == 0) dialPhones(n) }
                c.refresh()
            }.onFailure { lastError = it.message; Log.w(TAG, "verversen mislukt", it) }
            lastRefresh = now
            val after = c.eventCount()
            Log.i(TAG, "ververst: ${livePeers()} live, laatst gesynct ${lastSyncedAt}, $after events")
            report(context)
            // Nieuwe data via de sync: laat de watchface de knoppen opnieuw ophalen.
            if (after != before) SmartButtonComplication.requestUpdateAll(context)
        }
        c.dashboard(now).also { cached = it }
    }

    /** De Atomic-node van het horloge, gestart; null als het nog niet gekoppeld is. */
    suspend fun appNode(context: Context): AtomicNode? = lock.withLock {
        get(context)
        node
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

    suspend fun press(context: Context, button: WatchButton): Boolean = lock.withLock {
        val c = get(context) ?: return false
        runCatching { c.press(button, System.currentTimeMillis()) }
            .onFailure { lastError = it.message; Log.e(TAG, "loggen mislukt", it) }
            .isSuccess
    }

    /**
     * Na een tik: meteen naar de telefoon brengen nu het proces nog wakker is.
     * Daarna bevriest Samsung de app en zou de tik wachten tot de volgende keer.
     */
    suspend fun push(context: Context) = lock.withLock {
        val n = node ?: return@withLock
        // Live verbonden: de tik gaat al mee. Anders de telefoon zelf bellen.
        if (livePeers() == 0) {
            lastDial = 0L
            dialPhones(n)
        }
        lastRefresh = System.currentTimeMillis()
        Log.i(TAG, "na tik: ${livePeers()} live, laatst gesynct $lastSyncedAt")
        report(context)
    }
}
