package app.echo.platform

import com.sun.net.httpserver.HttpServer
import java.net.InetSocketAddress
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NavidromeQueueSafetyTest {
    @Test
    fun changedQueueSelectionOrPositionDoesNotSendSave() = runBlocking {
        val writes = AtomicInteger()
        fun snapshot(ids: List<String>, index: Int, position: Int) = JSONObject()
            .put("currentIndex", index).put("position", position)
            .put("entry", JSONArray(ids.map { JSONObject().put("id", it).put("suffix", "flac") }))
        val ids = listOf("a", "b", "a")
        val data = AtomicReference<Any>(snapshot(ids, 2, 12000))
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/rest/") { request ->
            val root = JSONObject().put("status", "ok")
            when (request.requestURI.path.substringAfterLast('/')) {
                "getOpenSubsonicExtensions.view" -> root.put("openSubsonicExtensions",
                    JSONArray().put(JSONObject().put("name", "indexBasedQueue")))
                "getPlayQueueByIndex.view" -> root.put("playQueueByIndex", data.get())
                "savePlayQueueByIndex.view" -> {
                    request.requestBody.use { it.readBytes() }
                    writes.incrementAndGet()
                }
                else -> root.put("status", "failed")
            }
            val body = JSONObject().put("subsonic-response", root).toString().toByteArray()
            request.sendResponseHeaders(200, body.size.toLong())
            request.responseBody.use { it.write(body) }
        }
        server.start()
        try {
            val api = MobileNavidrome("http://127.0.0.1:${server.address.port}/".toHttpUrl(), "", "test", true)
            val source = "navidrome-local"
            val view = api.account(source, "queue", 0)
            val initial = view["revision"] as String
            suspend fun save() = api.saveQueue(source, ids, 2, 12000, initial)
            for (changed in listOf(snapshot(ids, 0, 12000), snapshot(ids, 2, 12500),
                snapshot(listOf("a", "a", "b"), 2, 12000))) {
                data.set(changed)
                val error = runCatching { save() }.exceptionOrNull()
                assertEquals("navidromeQueueChanged", (error as CloudFailure).code)
            }
            for (invalid in listOf("invalid", JSONObject().put("entry", JSONArray().put(23)))) {
                data.set(invalid)
                val error = runCatching { save() }.exceptionOrNull()
                assertEquals("navidromeBadResponse", (error as CloudFailure).code)
            }
            assertEquals(0, writes.get())
            data.set(snapshot(ids, 2, 12000))
            save()
            assertEquals(1, writes.get())
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun continuationUsesTheExactSnapshotAndPreservesOccurrences() {
        val rows = List(1102) { mapOf("id" to if (it in 999..1001) "repeat" else it.toString()) }
        val page = mapOf("entries" to rows, "revision" to "first")
        val (initial, cursor) = requireNotNull(queueWindow(page, "first", 1000))
        assertEquals(100, initial.size)
        assertEquals(1100, cursor)
        assertEquals(listOf("repeat", "repeat", "1002"), initial.take(3).map { it["id"] })
        val (tail, done) = requireNotNull(queueWindow(page, "first", cursor!!))
        assertEquals(listOf("1100", "1101"), tail.map { it["id"] })
        assertNull(done)
        assertNull(queueWindow(page, "changed", 1000))
        assertNull(queueWindow(page, null, 1000))
    }

    @Test
    fun offlineRefreshKeepsOldMembersUntilEveryUniqueSongSucceeds() = runBlocking {
        val old = listOf("a", "b")
        val replacement = listOf("c", "d", "c")
        var published = old
        suspend fun refresh(fetch: suspend (String) -> Unit) = refreshOfflineGroup(
            replacement, true, { published = replacement }, fetch,
        )
        val offline = runCatching { refresh { if (it == "d") throw CloudFailure("network") } }
        assertEquals("network", (offline.exceptionOrNull() as CloudFailure).code)
        assertEquals(old, published)
        assertEquals(2, refresh { if (it == "d") throw CloudFailure("folderMissing") })
        assertEquals(old, published)
        val loaded = mutableListOf<String>()
        assertEquals(3, refresh {
            assertEquals(old, published)
            loaded.add(it)
        })
        assertEquals(listOf("c", "d"), loaded)
        assertEquals(replacement, published)
    }

    @Test
    fun firstDownloadCanResumeAfterInterruption() = runBlocking {
        var published = false
        val result = runCatching {
            refreshOfflineGroup(listOf("a", "b"), false, { published = true }) {
                assertTrue(published)
                throw CloudFailure("network")
            }
        }
        assertEquals("network", (result.exceptionOrNull() as CloudFailure).code)
        assertTrue(published)
    }
}
