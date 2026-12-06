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
        get() = prefs.getString("snapUrl", null)?.takeIf { it.isNotEmpty() }
        set(v) = prefs.edit().putString("snapUrl", v).apply()

    /** Authorization-header voor [snapUrl], alleen bij HA. */
    var snapAuth: String?
        get() = prefs.getString("snapAuth", null)?.takeIf { it.isNotEmpty() }
        set(v) = prefs.edit().putString("snapAuth", v).apply()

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

    /** Aantal live verbonden apparaten (meestal de telefoon). */
    fun livePeers(): Int {
        val n = node?.livePeerCount()?.toInt() ?: 0
        if (n > 0) lastConnectedAt = System.currentTimeMillis()
        return n
    }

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
            for (i in 0 until (peers?.length() ?: 0)) n.addPeer(peers!!.getString(i))
            withTimeoutOrNull(8_000) { n.syncNow(8_000u) }
            WatchCore.create(n, store.configJson!!, store.birthMs)
        }.onSuccess {
            core = it
            lastRefresh = System.currentTimeMillis()
            lastError = null
            Log.i(TAG, "kern draait: node ${node?.nodeId()?.take(12)}, ${livePeers()} live peers, ${it.eventCount()} events")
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
                // Eerst syncen met peers die nog niet live zijn, dan opnieuw lezen.
                withTimeoutOrNull(8_000) { node?.syncNow(8_000u) }
                c.refresh()
            }.onFailure { lastError = it.message; Log.w(TAG, "verversen mislukt", it) }
            lastRefresh = now
            val after = c.eventCount()
            Log.i(TAG, "ververst: ${livePeers()} live peers, $after events")
            // Nieuwe data via de sync: laat de watchface de knoppen opnieuw ophalen.
            if (after != before) SmartButtonComplication.requestUpdateAll(context)
        }
        c.dashboard(now).also { cached = it }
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
        val ok = withTimeoutOrNull(8_000) { runCatching { n.syncNow(8_000u) }.isSuccess }
        lastRefresh = System.currentTimeMillis()
        Log.i(TAG, "na tik: ${livePeers()} live peers, sync=${ok ?: "timeout"}")
    }
}
