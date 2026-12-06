package nl.ontola.babywatch.wear

import java.net.HttpURLConnection
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

/**
 * HTTPS naar een camera op het thuisnetwerk met een zelfondertekend
 * certificaat: alleen het certificaat waarvan de SHA-256-vingerafdruk bij
 * het koppelen is vastgelegd (trust on first use).
 */
object PinnedTls {
    private fun trustManager(pin: String) = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {}

        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
            val fp = MessageDigest.getInstance("SHA-256").digest(chain[0].encoded)
                .joinToString("") { "%02x".format(it) }
            if (!fp.equals(pin, ignoreCase = true)) throw CertificateException("Certificaat van de camera is veranderd")
        }

        override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
    }

    fun apply(conn: HttpURLConnection, pin: String?) {
        if (pin == null || conn !is HttpsURLConnection) return
        val ctx = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trustManager(pin)), null) }
        conn.sslSocketFactory = ctx.socketFactory
        // De naam klopt nooit (IP-adres); het certificaat zelf is gecontroleerd.
        conn.hostnameVerifier = javax.net.ssl.HostnameVerifier { _, _ -> true }
    }
}
