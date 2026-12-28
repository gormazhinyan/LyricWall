package app.lyricwall

import android.content.Context
import android.os.Build
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

object Net {
    private const val LIMIT = 4_000_000
    private var sockets: SSLSocketFactory? = null

    fun init(context: Context) {
        if (Build.VERSION.SDK_INT >= 30) return
        sockets = runCatching {
            val certificates = context.resources.openRawResource(R.raw.roots).use {
                CertificateFactory.getInstance("X.509").generateCertificates(it)
            }
            val store = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
                load(null, null)
                certificates.forEachIndexed { i, c -> setCertificateEntry("root$i", c) }
            }
            SSLContext.getInstance("TLS").apply { init(null, arrayOf(Both(manager(null), manager(store))), null) }.socketFactory
        }.getOrNull()
    }

    private fun manager(store: KeyStore?): X509TrustManager =
        TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).run {
            init(store)
            trustManagers.first { it is X509TrustManager } as X509TrustManager
        }

    private class Both(private val system: X509TrustManager, private val own: X509TrustManager) : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, type: String) = system.checkClientTrusted(chain, type)

        override fun checkServerTrusted(chain: Array<X509Certificate>, type: String) = try {
            system.checkServerTrusted(chain, type)
        } catch (e: CertificateException) {
            own.checkServerTrusted(chain, type)
        }

        override fun getAcceptedIssuers(): Array<X509Certificate> = system.acceptedIssuers + own.acceptedIssuers
    }

    fun text(address: String): String? = bytes(address)?.toString(Charsets.UTF_8)

    fun bytes(address: String): ByteArray? {
        val link = URL(address).openConnection() as? HttpURLConnection ?: return null
        try {
            if (link is HttpsURLConnection) sockets?.let { link.sslSocketFactory = it }
            link.connectTimeout = 8000
            link.readTimeout = 12000
            link.setRequestProperty("User-Agent", "LyricWall/${BuildConfig.VERSION_NAME} (Android)")
            val code = link.responseCode
            if (code == 429 || code >= 500) throw IOException("HTTP $code")
            if (code != 200) return null
            val out = ByteArrayOutputStream()
            val part = ByteArray(16_384)
            link.inputStream.use { input ->
                while (true) {
                    val n = input.read(part)
                    if (n < 0) break
                    out.write(part, 0, n)
                    if (out.size() > LIMIT) return null
                }
            }
            return out.toByteArray()
        } catch (e: IOException) {
            throw e
        } catch (e: RuntimeException) {
            throw IOException(e)
        } finally {
            link.disconnect()
        }
    }
}
