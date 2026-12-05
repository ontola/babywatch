package nl.ontola.babywatch.wear

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import uniffi.babywatch_core.WatchButton
import uniffi.babywatch_core.WatchCore
import uniffi.babywatch_core.WatchDashboard

/** Configuratie die de telefoon via de Data Layer stuurt. De secret staat versleuteld. */
class ConfigStore(context: Context) {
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

    val hasCamera: Boolean
        get() = !haUrl.isNullOrEmpty() && !haToken.isNullOrEmpty() && !cameraEntity.isNullOrEmpty()

    val isSetUp: Boolean get() = !configJson.isNullOrEmpty() && !secret.isNullOrEmpty()
}

/**
 * Eén gedeelde Rust-kern voor het hele horloge-proces. De data staat lokaal;
 * de kern synct via Iroh met de telefoon. Hooguit eens per minuut opnieuw lezen.
 */
object Core {
    private val lock = Mutex()
    private var core: WatchCore? = null
    private var lastRefresh = 0L

    fun reset() {
        core = null
        lastRefresh = 0L
    }

    private suspend fun get(context: Context): WatchCore? {
        core?.let { return it }
        val store = ConfigStore(context)
        if (!store.isSetUp) return null
        // Eigen lokale Atomic-store op het horloge; synct peer-to-peer met de telefoon.
        val dataDir = context.filesDir.resolve("atomic").absolutePath
        return WatchCore.connect(dataDir, store.configJson!!, store.secret!!, store.birthMs).also {
            core = it
            lastRefresh = System.currentTimeMillis()
        }
    }

    suspend fun dashboard(context: Context): WatchDashboard? = lock.withLock {
        val c = runCatching { get(context) }.getOrNull() ?: return null
        val now = System.currentTimeMillis()
        if (now - lastRefresh > 60_000) {
            runCatching { c.refresh() }
            lastRefresh = now
        }
        c.dashboard(now)
    }

    suspend fun press(context: Context, button: WatchButton): Boolean = lock.withLock {
        val c = runCatching { get(context) }.getOrNull() ?: return false
        runCatching { c.press(button, System.currentTimeMillis()) }.isSuccess
    }
}
