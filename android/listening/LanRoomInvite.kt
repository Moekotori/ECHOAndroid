package app.echo.android.listening

import java.net.InetAddress
import java.net.Proxy
import java.net.URI
import java.net.UnknownHostException
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Base64
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.CertificatePinner
import okhttp3.OkHttpClient
import org.json.JSONObject

/** A Steam desktop LAN room gives each invitation its own TLS trust anchor. */
internal class LanRoomInvite private constructor(
    val roomId: String,
    val invitation: String,
    private val endpoints: List<Pair<InetAddress, Int>>,
    private val certificate: X509Certificate,
) {
    fun routes(base: OkHttpClient): List<Pair<OkHttpClient, String>> {
        val store = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
            load(null)
            setCertificateEntry("room", certificate)
        }
        val trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply {
            init(store)
        }.trustManagers.filterIsInstance<X509TrustManager>().single()
        val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
        return endpoints.map { (address, port) ->
            val client = base.newBuilder()
                .proxy(Proxy.NO_PROXY)
                .dns(object : okhttp3.Dns {
                    override fun lookup(hostname: String): List<InetAddress> =
                        if (hostname == TLS_NAME) listOf(address) else throw UnknownHostException()
                })
                .sslSocketFactory(tls.socketFactory, trust)
                .certificatePinner(CertificatePinner.Builder().add(TLS_NAME, CertificatePinner.pin(certificate)).build())
                .connectTimeout(1500, TimeUnit.MILLISECONDS)
                .build()
            client to "wss://$TLS_NAME:$port/v1/socket"
        }
    }

    companion object {
        private const val TLS_NAME = "echo-listening.local"

        /** Ordinary relay invitations have no LAN fields. Malformed LAN credentials must fail closed. */
        fun parse(input: String): LanRoomInvite? {
            if (!input.contains("echo-listen:")) return null
            val encoded = input.substringAfter("echo-listen:").takeWhile { !it.isWhitespace() }
            require(encoded.length in 1..2048)
            val json = JSONObject(String(Base64.getUrlDecoder().decode(encoded), Charsets.UTF_8))
            if (!json.optBoolean("lan")) {
                require(!json.has("lanInvite"))
                return null
            }
            val route = json.getJSONObject("lanInvite")
            val addresses = route.getJSONArray("endpoints")
            require(addresses.length() in 1..8)
            val endpoints = (0 until addresses.length()).map { index ->
                val endpoint = addresses.getString(index)
                val uri = URI("wss://$endpoint")
                val literal = requireNotNull(uri.host).removeSurrounding("[", "]")
                require(uri.rawAuthority == endpoint && uri.userInfo == null && uri.port in 1..65535)
                require(literal.matches(Regex("[0-9]{1,3}(\\.[0-9]{1,3}){3}")) ||
                    (':' in literal && literal.matches(Regex("[0-9a-fA-F:]+"))))
                val address = if (':' in literal) InetAddress.getByName(literal) else {
                    InetAddress.getByAddress(literal.split('.').map {
                        val octet = it.toInt()
                        require(it == octet.toString() && octet in 0..255)
                        octet.toByte()
                    }.toByteArray())
                }
                val bytes = address.address
                require(if (bytes.size == 4) address.isSiteLocalAddress || address.isLinkLocalAddress
                        else (bytes[0].toInt() and 0xfe) == 0xfc)
                address to uri.port
            }
            require(json.getString("server").trimEnd('/') == "wss://${addresses.getString(0)}")
            val room = json.getString("roomId")
            val token = json.getString("invitation")
            require(room.matches(Regex("[a-zA-Z0-9-]{1,64}")) && token.matches(Regex("[a-zA-Z0-9_-]{43}")))
            val der = route.getString("certificate")
            require(der.length in 100..768)
            val cert = CertificateFactory.getInstance("X.509")
                .generateCertificate(Base64.getUrlDecoder().decode(der).inputStream()) as X509Certificate
            return LanRoomInvite(room, token, endpoints.distinct(), cert)
        }
    }
}

