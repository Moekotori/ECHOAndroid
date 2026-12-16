package app.echo.platform

import java.net.InetAddress
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.util.Base64
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

class LanListeningHostTest {
    @Test fun authenticatesPinnedTlsGuestAndSendsProgrammeAndBinaryFrames() {
        LanListeningHost("127.0.0.1", "Host", "Demo") {}.use { host ->
            val invite = JSONObject(String(Base64.getUrlDecoder().decode(host.invite.removePrefix("echo-listen:")), Charsets.UTF_8))
            val routes = invite.getJSONObject("lanInvite")
            val der = Base64.getUrlDecoder().decode(routes.getString("certificate"))
            val certificate = CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream())
            val store = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
                load(null)
                setCertificateEntry("room", certificate)
            }
            val trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply {
                init(store)
            }.trustManagers.filterIsInstance<X509TrustManager>().single()
            val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
            val http = OkHttpClient.Builder().sslSocketFactory(tls.socketFactory, trust)
                .dns(object : Dns {
                    override fun lookup(hostname: String): List<InetAddress> = listOf(InetAddress.getLoopbackAddress())
                }).build()
            val received = LinkedBlockingQueue<Any>()
            val port = routes.getJSONArray("endpoints").getString(0).substringAfterLast(':')
            val socket = http.newWebSocket(Request.Builder().url("wss://echo-listening.local:$port/v1/socket").build(),
                object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) {
                        val data = JSONObject().put("protocol", 1).put("name", "Guest")
                            .put("roomId", invite.getString("roomId")).put("invitation", invite.getString("invitation"))
                        webSocket.send(JSONObject().put("id", "1").put("type", "hello").put("data", data).toString())
                    }
                    override fun onMessage(webSocket: WebSocket, text: String) { received.add(JSONObject(text)) }
                    override fun onMessage(webSocket: WebSocket, bytes: ByteString) { received.add(bytes) }
                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { received.add(t) }
                })
            try {
                val room = received.poll(4, TimeUnit.SECONDS)
                assertEquals("room", (room as JSONObject).getString("type"))
                val hello = received.poll(4, TimeUnit.SECONDS)
                val result = (hello as JSONObject).getJSONObject("result")
                assertEquals(256_000, result.getJSONObject("capabilities").getInt("fixedAudioBitrate"))
                assertNotNull(result.getString("resumeToken"))
                host.programme("playing", 1L, "Song", "Artist", "")
                host.audio(byteArrayOf(1, 2, 3))
                var audio: ByteString? = null
                repeat(3) {
                    if (audio == null) audio = received.poll(4, TimeUnit.SECONDS) as? ByteString
                }
                assertEquals(listOf<Byte>(1, 2, 3), audio?.toByteArray()?.toList())
            } finally {
                socket.cancel()
                http.dispatcher.executorService.shutdown()
                http.connectionPool.evictAll()
            }
        }
    }
}
