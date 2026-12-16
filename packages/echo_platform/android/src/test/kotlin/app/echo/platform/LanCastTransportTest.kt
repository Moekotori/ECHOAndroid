package app.echo.platform

import app.echo.android.connect.EchoDlnaClient
import app.echo.android.connect.EchoDlnaHttpTransport
import app.echo.android.connect.EchoDlnaSoap
import app.echo.android.connect.EchoLinkCastBody
import app.echo.android.connect.EchoLinkCastFormat
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.connect.EchoLinkCastPublication
import app.echo.android.connect.EchoLinkCastServer
import app.echo.android.connect.EchoLinkCastSourceTrack
import app.echo.android.connect.EchoPhoneLibraryRoutes
import app.echo.android.model.connect.EchoRemoteSourceRange
import app.echo.android.model.library.CueCdImagePcm
import app.echo.android.model.connect.EchoDlnaService
import app.echo.android.model.connect.EchoLanRenderer
import app.echo.android.model.connect.EchoLanRendererKind
import com.sun.net.httpserver.HttpServer
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.util.concurrent.ConcurrentLinkedQueue
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeNotNull
import org.junit.Test

class LanCastTransportTest {
    @Test
    fun suffixRangesStayWithinTheOriginalFile() {
        val length = 5L * 1024 * 1024 * 1024
        assertEquals((length - 16L) to (length - 1L), EchoLinkCastPolicy.parseRange("bytes=-16", length))
        assertEquals(0L to 3L, EchoLinkCastPolicy.parseRange("bytes=-16", 4L))
        assertNull(EchoLinkCastPolicy.parseRange("bytes=-0", length))
        assertNull(EchoLinkCastPolicy.parseRange("bytes=-16", null))
    }

    @Test
    fun checksReadabilityAndNegotiatesCdImageByteOrderBeforeGranting() {
        val image = EchoLinkCastPublication(
            "local", "bin", "content://fixture/disc.bin", title = "Disc", artist = "",
            sourceRange = EchoRemoteSourceRange(0.013333, 0.026667), cdImagePcm = CueCdImagePcm.BigEndian,
        )
        var canRead = false
        var probes = 0
        val routes = EchoPhoneLibraryRoutes(
            "token", "http://127.0.0.1", { _, _, _ -> error("unexpected page") }, { image },
            canRead = { probes++; canRead },
        )
        val path = "/echo-link/phone/v1/library/track?id=bin&sourceRange=1"
        val headers = mapOf("authorization" to "Bearer token")
        assertEquals(401, routes.metadata("$path&cdImagePcm=1", emptyMap())?.status)
        assertEquals(415, routes.metadata(path, headers)?.status)
        assertEquals(0, probes)
        val unreadable = routes.metadata("$path&cdImagePcm=1", headers)
        assertEquals(404, unreadable?.status)
        assertTrue(unreadable?.body?.contains("track_unreadable") == true)
        canRead = true
        val granted = routes.metadata("$path&cdImagePcm=1", headers)
        assertEquals(200, granted?.status)
        assertTrue(granted?.body?.contains("\"cdImagePcm\":\"be\"") == true)
    }

    @Test
    fun originalDsdFormatStaysTheSameAfterProbing() {
        val wv = ByteArray(32).apply { "wvpk".encodeToByteArray().copyInto(this) }
        assertEquals("wavpack", EchoLinkCastFormat.sniff(wv)?.codec)
        wv[27] = 0x80.toByte()
        val wavPackDsd = EchoLinkCastFormat.fromTrack("test.wv", "audio/x-wavpack-dsd", 2_822_400, 1, 2, "dsd")
        assertEquals(wavPackDsd, EchoLinkCastFormat.merge(wavPackDsd, EchoLinkCastFormat.sniff(wv)))

        val dff = ByteArray(16).apply {
            "FRM8".encodeToByteArray().copyInto(this)
            "DSD ".encodeToByteArray().copyInto(this, 12)
        }
        val dst = EchoLinkCastFormat.fromTrack("test.dff", "audio/x-dff-dst", 2_822_400, 1, 2, "dsd")
        assertEquals(dst, EchoLinkCastFormat.merge(dst, EchoLinkCastFormat.sniff(dff)))
    }

    @Test
    fun rendererReceivesAudioAndRespondsToTransportControls() {
        // Production DLNA intentionally rejects loopback control URLs.
        val address = NetworkInterface.getNetworkInterfaces().toList().asSequence()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList().asSequence() }
            .filterIsInstance<Inet4Address>()
            .firstOrNull { it.isSiteLocalAddress }
        assumeNotNull(address)
        val host = checkNotNull(address).hostAddress
        val audio = listOf(ByteArray(256) { it.toByte() }, ByteArray(384) { (it * 3).toByte() })
        val publisher = EchoLinkCastServer(
            openBody = { uri, offset ->
                val bytes = audio[uri.substringAfterLast('/').substringBefore('.').toInt()]
                EchoLinkCastBody(bytes.inputStream(offset.toInt(), bytes.size - offset.toInt()), bytes.size.toLong(), "audio/mpeg")
            },
            allowedPeerHost = { host },
            bindHost = host,
        )
        val receiver = HttpServer.create(InetSocketAddress(address, 0), 0)
        val requests = ConcurrentLinkedQueue<String>()
        val received = ConcurrentLinkedQueue<ByteArray>()
        val http = OkHttpClient.Builder().callTimeout(java.time.Duration.ofSeconds(2)).build()
        var current = ""
        var next = ""
        var position = "00:00:00"
        var state = "STOPPED"
        var volume = "40"
        receiver.createContext("/control") { exchange ->
            exchange.use {
                val action = exchange.requestHeaders.getFirst("SOAPAction").trim('"').substringAfter('#')
                val body = exchange.requestBody.bufferedReader().use { it.readText() }
                requests.add(action)
                val response = when (action) {
                    "SetAVTransportURI" -> { current = checkNotNull(EchoDlnaSoap.xmlText(body, "CurrentURI")); "" }
                    "SetNextAVTransportURI" -> { next = checkNotNull(EchoDlnaSoap.xmlText(body, "NextURI")); "" }
                    "Play" -> {
                        if (state != "PAUSED_PLAYBACK") {
                            val head = Request.Builder().url(current).head().build()
                            val length = http.newCall(head).execute().use { check(it.code == 200); it.header("Content-Length") }
                            val range = Request.Builder().url(current).header("Range", "bytes=1-4").build()
                            http.newCall(range).execute().use {
                                check(it.code == 206 && it.header("Content-Range") == "bytes 1-4/$length")
                                received.add(checkNotNull(it.body).bytes())
                            }
                            http.newCall(Request.Builder().url(current).build()).execute().use {
                                check(it.code == 200)
                                received.add(checkNotNull(it.body).bytes())
                            }
                        }
                        state = "PLAYING"
                        ""
                    }
                    "Pause" -> { state = "PAUSED_PLAYBACK"; "" }
                    "Stop" -> { state = "STOPPED"; "" }
                    "Seek" -> { position = checkNotNull(EchoDlnaSoap.xmlText(body, "Target")); "" }
                    "GetTransportInfo" -> "<CurrentTransportState>$state</CurrentTransportState>"
                    "GetPositionInfo" -> "<TrackURI>$current</TrackURI><RelTime>$position</RelTime><TrackDuration>00:01:00</TrackDuration>"
                    "SetVolume" -> { volume = checkNotNull(EchoDlnaSoap.xmlText(body, "DesiredVolume")); "" }
                    "GetVolume" -> "<CurrentVolume>$volume</CurrentVolume>"
                    else -> error("Unexpected operation $action")
                }
                val responseBytes = "<${action}Response>$response</${action}Response>".toByteArray()
                exchange.sendResponseHeaders(200, responseBytes.size.toLong())
                exchange.responseBody.write(responseBytes)
            }
        }
        try {
            receiver.start()
            val port = publisher.start()
            val tracks = audio.indices.map { i ->
                EchoLinkCastSourceTrack("track-$i", "content://fixture/$i.mp3", "Track $i", "Artist")
                    .castPublication(host)
            }
            val items = publisher.publish(tracks, host, port)
            val control = "http://$host:${receiver.address.port}/control"
            val target = EchoLanRenderer(
                id = "dlna-test", name = "Software renderer", host = host, kind = EchoLanRendererKind.Dlna,
                avTransport = EchoDlnaService("urn:schemas-upnp-org:service:AVTransport:1", control),
                renderingControl = EchoDlnaService("urn:schemas-upnp-org:service:RenderingControl:1", control),
            )
            val dlna = EchoDlnaClient(EchoDlnaHttpTransport(2_000, 4_000))
            dlna.play(target, items[0], positionMs = 12_000, next = items[1])
            assertEquals(items[0].streamUrl, dlna.positionInfo(target).trackUri)
            assertEquals(12_000L, dlna.positionInfo(target).positionMs)
            assertEquals(items[1].streamUrl, next)
            dlna.pause(target)
            assertEquals("PAUSED_PLAYBACK", dlna.transportState(target))
            dlna.resume(target)
            assertEquals("PLAYING", dlna.transportState(target))
            dlna.setVolume(target, 63)
            assertEquals(63, dlna.volume(target))
            dlna.play(target, items[1])
            assertEquals(items[1].streamUrl, dlna.positionInfo(target).trackUri)
            dlna.stop(target)
            assertEquals("STOPPED", dlna.transportState(target))
            assertEquals(2, requests.count { it == "SetAVTransportURI" })
            for (bytes in audio) {
                assertArrayEquals(bytes.copyOfRange(1, 5), received.remove())
                assertArrayEquals(bytes, received.remove())
            }
            assertEquals(0, received.size)
        } finally {
            receiver.stop(0)
            publisher.stop()
        }
    }
}
