package app.echo.android.connect

import java.io.File
import java.io.FileInputStream
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class EchoLinkCastServerTest {
    @Test
    fun registeredPhoneCastAllowsOnlyThePreparedQueueWhenSharingIsOff() {
        val sessionToken = EchoLinkCastPolicy.newToken()
        val sharedId = "bG9jYWw"
        val shared = EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), "local", "song",
            title = "Song", artist = "Artist")
        val sharing = java.util.concurrent.atomic.AtomicBoolean(false)
        val server = EchoLinkCastServer(
            openBody = EchoLinkCastBodyFactory { _, start ->
                EchoLinkCastBody(byteArrayOf(1, 2, 3).drop(start.toInt()).toByteArray().inputStream(), 3, "audio/mpeg")
            },
            bindHost = "127.0.0.1",
            authenticatePeer = { path, headers ->
                EchoPhoneLibraryRoutes(sessionToken, "", { _, _, _ -> error("unused") }, { null })
                    .authenticatesPeer(path, headers)
            },
            resolvePublication = { path -> if (path.endsWith("/$sharedId")) shared to false else null },
            allowSharedPublication = sharing::get,
        )
        val client = OkHttpClient()
        try {
            val port = server.start()
            val candidate = server.prepare(listOf(shared, shared.copy(token = EchoLinkCastPolicy.newToken())),
                "127.0.0.1", port, registeredPhoneToken = sessionToken)
            assertEquals(2, candidate.items.map { it.id }.distinct().size)
            val item = candidate.items.first()
            assertTrue(item.streamUrl.endsWith("/echo-link/phone-stream/$sessionToken/${item.id}"))
            val request = Request.Builder().url(item.streamUrl).header("Authorization", "Bearer $sessionToken")
                .header("Range", "bytes=1-2").get().build()
            client.newCall(request).execute().use {
                assertEquals(206, it.code)
                assertEquals(listOf<Byte>(2, 3), checkNotNull(it.body).bytes().toList())
            }
            val catalogue = Request.Builder().url("http://127.0.0.1:$port/echo-link/phone-stream/$sessionToken/$sharedId").build()
            client.newCall(catalogue).execute().use { assertEquals(404, it.code) }
            sharing.set(true)
            client.newCall(catalogue).execute().use { assertEquals(200, it.code) }
            server.rollback(candidate)
            client.newCall(request).execute().use { assertEquals(404, it.code) }
        } finally { server.stop() }
    }

    @Test fun reusesTheSelectedFixedPortAndRejectsAnOccupiedPortWithoutFallback() {
        val occupied = java.net.ServerSocket(0, 1, java.net.InetAddress.getByName("127.0.0.1"))
        val selected = occupied.localPort
        fun create() = EchoLinkCastServer(EchoLinkCastBodyFactory { _, _ -> null }, bindHost = "127.0.0.1", bindPort = selected)
        val blocked = create()
        try {
            try { blocked.start(); org.junit.Assert.fail("Occupied fixed port accepted") }
            catch (_: java.net.BindException) { }
            assertFalse(blocked.isRunning)
            assertEquals(0, blocked.localPort)
            occupied.close()
            repeat(2) {
                val server = create()
                try { assertEquals(selected, server.start()) }
                finally { server.stop() }
            }
        } finally { occupied.close(); blocked.stop() }
    }

    @Test
    fun candidateCanUseNewPeerWithoutOpeningOldQueueToIt() {
        val server = EchoLinkCastServer(openBody = EchoLinkCastBodyFactory { _, _ ->
            EchoLinkCastBody(java.io.ByteArrayInputStream(byteArrayOf(1)), 1L, "audio/mpeg")
        }, allowedPeerHost = { "203.0.113.9" }, bindHost = "127.0.0.1")
        val client = OkHttpClient()
        fun status(url: String) = client.newCall(Request.Builder().url(url).build()).execute().use { it.code }
        try {
            val port = server.start()
            val old = server.publish(listOf(EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), "old", "old",
                title = "Old", artist = "Artist", peerHost = "203.0.113.9")), "127.0.0.1", port).single()
            val candidate = server.prepare(listOf(EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), "new", "new",
                title = "New", artist = "Artist", peerHost = "127.0.0.1")), "127.0.0.1", port)
            assertEquals(403, status(old.streamUrl))
            assertEquals(200, status(candidate.items.single().streamUrl))
            server.rollback(candidate)
            assertEquals(403, status(old.streamUrl))
            assertEquals(403, status(candidate.items.single().streamUrl))
        } finally { server.stop() }
    }

    @Test
    fun replacementKeepsOldUrlsUntilCommitAndRollbackPreservesThem() {
        val server = EchoLinkCastServer(openBody = EchoLinkCastBodyFactory { _, _ ->
            EchoLinkCastBody(java.io.ByteArrayInputStream(byteArrayOf(1)), 1L, "audio/mpeg")
        }, bindHost = "127.0.0.1")
        val client = OkHttpClient()
        fun publication(id: String) = EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), id, id, title = id, artist = "Artist")
        fun status(url: String) = client.newCall(Request.Builder().url(url).build()).execute().use { it.code }
        try {
            val port = server.start()
            val old = server.publish(listOf(publication("old")), "127.0.0.1", port).single().streamUrl
            val rejected = server.prepare(listOf(publication("rejected")), "127.0.0.1", port)
            assertEquals(200, status(old))
            assertEquals(200, status(rejected.items.single().streamUrl))
            server.rollback(rejected)
            assertEquals(200, status(old))
            assertEquals(404, status(rejected.items.single().streamUrl))

            val accepted = server.prepare(listOf(publication("accepted")), "127.0.0.1", port)
            assertEquals(200, status(old))
            assertTrue(server.commit(accepted))
            server.rollback(rejected) // A late callback cannot roll back the committed queue.
            assertEquals(404, status(old))
            assertEquals(200, status(accepted.items.single().streamUrl))
        } finally { server.stop() }
    }

    @Test
    fun stoppedPreparationCannotCommitAfterServerRestarts() {
        val server = EchoLinkCastServer(openBody = EchoLinkCastBodyFactory { _, _ -> null }, bindHost = "127.0.0.1")
        try {
            val prepared = server.prepare(listOf(EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), "old", "old",
                title = "Old", artist = "Artist")), "127.0.0.1", server.start())
            server.stop()
            server.start()
            assertFalse(server.commit(prepared))
            server.rollback(prepared)
            assertFalse(server.hasPublications)
        } finally { server.stop() }
    }

    @Test
    fun stopClosesAcceptedClientsWithoutWaitingForTheirReadTimeout() {
        val opened = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        val server = EchoLinkCastServer(openBody = EchoLinkCastBodyFactory { _, _ ->
            opened.countDown()
            runCatching { release.await(1, java.util.concurrent.TimeUnit.SECONDS) }
            EchoLinkCastBody(java.io.ByteArrayInputStream(byteArrayOf(1)), 1L, "application/octet-stream")
        }, bindHost = "127.0.0.1")
        try {
            val port = server.start()
            val url = server.publish(listOf(EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), "song", "source",
                title = "Song", artist = "Artist")), "127.0.0.1", port).single().streamUrl
            java.net.Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 1000
                socket.getOutputStream().write("GET ${java.net.URI(url).rawPath} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".toByteArray())
                socket.getOutputStream().flush()
                assertTrue(opened.await(1, java.util.concurrent.TimeUnit.SECONDS))
                server.stop()
                assertEquals(-1, socket.getInputStream().read())
            }
        } finally { release.countDown(); server.stop() }
    }

    @Test
    fun successfulBodyTransfersRefreshIdleTimeWithoutWaitingTwentyMinutes() {
        val clock = java.util.concurrent.atomic.AtomicLong(1000L)
        val file = File.createTempFile("echo-cast-progress", ".bin")
        file.writeBytes(ByteArray(200000))
        val server = EchoLinkCastServer(
            openBody = EchoLinkCastBodyFactory { _, _ ->
                val input = object : java.io.FilterInputStream(FileInputStream(file)) {
                    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                        val read = super.read(buffer, offset, length)
                        if (read > 0) clock.addAndGet(EchoLinkCastPolicy.IdleTimeoutMs + 1000)
                        return read
                    }
                }
                EchoLinkCastBody(input, totalLength = null, mimeType = "application/octet-stream")
            }, bindHost = "127.0.0.1", nowMs = { clock.get() },
        )
        try {
            val port = server.start()
            val items = server.publish(listOf(EchoLinkCastPublication(EchoLinkCastPolicy.newToken(), "song",
                file.toURI().toString(), title = "Song", artist = "Artist")), "127.0.0.1", port)
            OkHttpClient().newCall(Request.Builder().url(items.single().streamUrl).build()).execute().use {
                assertEquals(200000, it.body!!.bytes().size)
            }
            assertFalse(server.isIdle(clock.get(), timeoutMs = 1000))
            assertTrue(server.isIdle(clock.get() + 1001, timeoutMs = 1000))
        } finally { server.stop(); file.delete() }
    }

    @Test
    fun servesFullBodyRangeAndRejectsUnknownToken() {
        val payload = ByteArray(256) { index -> index.toByte() }
        val file = File.createTempFile("echo-cast", ".bin")
        file.writeBytes(payload)
        val server = EchoLinkCastServer(
            openBody = fileOpener(file),
            bindHost = "127.0.0.1",
        )
        try {
            val port = server.start()
            val token = EchoLinkCastPolicy.newToken()
            val items = server.publish(
                listOf(
                    EchoLinkCastPublication(
                        token = token,
                        trackId = "track-1",
                        uri = file.toURI().toString(),
                        title = "Song",
                        artist = "Artist",
                    ),
                ),
                host = "127.0.0.1",
                boundPort = port,
            )
            assertEquals(1, items.size)
            val client = OkHttpClient()
            val url = items.single().streamUrl
            client.newCall(Request.Builder().url(url).build()).execute().use { response ->
                assertEquals(200, response.code)
                assertEquals("bytes", response.header("Accept-Ranges"))
                assertTrue(response.body!!.bytes().contentEquals(payload))
            }
            client.newCall(
                Request.Builder().url(url).header("Range", "bytes=10-19").build(),
            ).execute().use { response ->
                assertEquals(206, response.code)
                assertEquals("bytes 10-19/256", response.header("Content-Range"))
                assertTrue(response.body!!.bytes().contentEquals(payload.copyOfRange(10, 20)))
            }
            client.newCall(Request.Builder().url(url + "nope").build()).execute().use { response ->
                assertEquals(404, response.code)
            }
        } finally {
            server.stop()
            file.delete()
        }
    }

    @Test
    fun rejectsDisallowedPeer() {
        val file = File.createTempFile("echo-cast-peer", ".bin")
        file.writeBytes(byteArrayOf(1, 2, 3, 4))
        val server = EchoLinkCastServer(
            openBody = fileOpener(file),
            allowedPeerHost = { "203.0.113.9" },
            bindHost = "127.0.0.1",
        )
        try {
            val port = server.start()
            val token = EchoLinkCastPolicy.newToken()
            val items = server.publish(
                listOf(
                    EchoLinkCastPublication(
                        token = token,
                        trackId = "track-1",
                        uri = file.toURI().toString(),
                        title = "Song",
                        artist = "Artist",
                    ),
                ),
                host = "127.0.0.1",
                boundPort = port,
            )
            OkHttpClient().newCall(Request.Builder().url(items.single().streamUrl).build()).execute().use { response ->
                assertEquals(403, response.code)
            }
        } finally {
            server.stop()
            file.delete()
        }
    }

    @Test
    fun advertisesSniffedFlacOnOriginalStream() {
        val payload = ByteArray(64)
        "fLaC".encodeToByteArray().copyInto(payload)
        payload[7] = 34
        val packedRate = 96_000
        payload[18] = (packedRate shr 12).toByte()
        payload[19] = ((packedRate shr 4) and 0xFF).toByte()
        payload[20] = (((packedRate and 0x0F) shl 4) or (1 shl 1) or (23 shr 4)).toByte()
        payload[21] = ((23 and 0x0F) shl 4).toByte()
        val file = File.createTempFile("echo-cast-flac", ".bin")
        file.writeBytes(payload)
        val server = EchoLinkCastServer(openBody = fileOpener(file), bindHost = "127.0.0.1")
        try {
            val port = server.start()
            val token = EchoLinkCastPolicy.newToken()
            val items = server.publish(
                listOf(
                    EchoLinkCastPublication(
                        token = token,
                        trackId = "hires",
                        uri = file.toURI().toString(),
                        title = "Song",
                        artist = "Artist",
                    ),
                ),
                host = "127.0.0.1",
                boundPort = port,
            )
            OkHttpClient().newCall(Request.Builder().url(items.single().streamUrl).build()).execute().use { response ->
                assertEquals(200, response.code)
                assertEquals("audio/flac", response.header("Content-Type"))
                assertEquals("flac", response.header("X-ECHO-Link-Codec"))
                assertEquals("96000", response.header("X-ECHO-Link-Sample-Rate"))
                assertEquals("24", response.header("X-ECHO-Link-Bit-Depth"))
                assertEquals("2", response.header("X-ECHO-Link-Channels"))
                assertEquals("1", response.header("X-ECHO-Link-Lossless"))
            }
        } finally {
            server.stop()
            file.delete()
        }
    }

    @Test
    fun servesLocalArtworkUrl() {
        val audio = File.createTempFile("echo-cast-audio", ".bin")
        val art = File.createTempFile("echo-cast-art", ".jpg")
        audio.writeBytes(byteArrayOf(1, 2, 3, 4))
        art.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte()))
        val server = EchoLinkCastServer(openBody = { uri, start ->
            val file = if (uri == art.toURI().toString()) art else audio
            val stream = FileInputStream(file)
            if (start > 0L) stream.channel.position(start)
            EchoLinkCastBody(stream, file.length(), "application/octet-stream")
        }, bindHost = "127.0.0.1")
        try {
            val port = server.start()
            val token = EchoLinkCastPolicy.newToken()
            val artToken = EchoLinkCastPolicy.newToken()
            val items = server.publish(
                listOf(
                    EchoLinkCastPublication(
                        token = token,
                        trackId = "t",
                        uri = audio.toURI().toString(),
                        title = "Song",
                        artist = "Artist",
                        artworkUrl = art.toURI().toString(),
                        artworkToken = artToken,
                    ),
                ),
                host = "127.0.0.1",
                boundPort = port,
            )
            val artworkUrl = items.single().artworkUrl
            checkNotNull(artworkUrl)
            assertTrue(artworkUrl.contains("/echo-link/cast-art/"))
            OkHttpClient().newCall(Request.Builder().url(artworkUrl).build()).execute().use { response ->
                assertEquals(200, response.code)
                assertEquals("image/jpeg", response.header("Content-Type"))
                assertEquals(3, response.body!!.bytes().size)
            }
        } finally {
            server.stop()
            audio.delete()
            art.delete()
        }
    }

    @Test
    fun hostnameAllowListDoesNotBlockLanIpPeer() {
        val file = File.createTempFile("echo-cast-host", ".bin")
        file.writeBytes(byteArrayOf(9, 8, 7, 6))
        val server = EchoLinkCastServer(
            openBody = fileOpener(file),
            allowedPeerHost = { "pc.local" },
            bindHost = "127.0.0.1",
        )
        try {
            val port = server.start()
            val token = EchoLinkCastPolicy.newToken()
            val items = server.publish(
                listOf(
                    EchoLinkCastPublication(
                        token = token,
                        trackId = "track-1",
                        uri = file.toURI().toString(),
                        title = "Song",
                        artist = "Artist",
                    ),
                ),
                host = "127.0.0.1",
                boundPort = port,
            )
            OkHttpClient().newCall(Request.Builder().url(items.single().streamUrl).build()).execute().use { response ->
                assertEquals(200, response.code)
            }
            assertFalse(server.isIdle(System.currentTimeMillis(), timeoutMs = 60_000))
            assertTrue(server.isIdle(System.currentTimeMillis() + 2_000, timeoutMs = 1_000))
        } finally {
            server.stop()
            file.delete()
        }
    }

    private fun fileOpener(file: File) = EchoLinkCastBodyFactory { _, startByte ->
        val stream = FileInputStream(file)
        if (startByte > 0L) stream.channel.position(startByte)
        EchoLinkCastBody(
            stream = stream,
            totalLength = file.length(),
            mimeType = "application/octet-stream",
        )
    }
}
