package app.echo.platform

import android.content.Context
import android.net.Network
import android.net.Uri
import android.os.SystemClock
import java.net.InetAddress
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.Dns
import okhttp3.OkHttpClient
import org.json.JSONObject

/** Completed originals are published as one directory and reopened through the stable media URI. */
internal class NavidromeOffline(context: Context) {
    private val root = File(context.filesDir, "navidrome-offline")
    private val documents = NavidromeOfflineDocuments(context.contentResolver)
    private val changes = Mutex()
    private val downloads = cloudDirectoryHttp.newBuilder().callTimeout(0, TimeUnit.MILLISECONDS)
        .readTimeout(30, TimeUnit.SECONDS).build()
    private var wifiDownloads: Pair<Network, OkHttpClient>? = null

    private fun downloadClient(network: Network?): OkHttpClient {
        if (network == null) return downloads
        wifiDownloads?.takeIf { it.first == network }?.let { return it.second }
        val client = downloads.newBuilder()
            .socketFactory(network.socketFactory)
            .dns(object : Dns {
                override fun lookup(hostname: String): List<InetAddress> = network.getAllByName(hostname).toList()
            })
            .build()
        wifiDownloads = network to client
        return client
    }

    fun audio(resource: NavidromeMedia): Uri? = entry(resource)?.let { audio(it, verify = true) }

    private fun audio(entry: File, verify: Boolean): Uri? = File(entry, "audio").takeIf(File::isFile)?.let(Uri::fromFile)
        ?: runCatching { documents.readAudio(entry, verify) }.getOrNull()

    suspend fun setDirectory(source: String, tree: Uri?) = changes.withLock { documents.select(directory(source), tree) }

    fun location(source: String): String? = documents.label(directory(source))

    fun lyrics(resource: NavidromeMedia): Map<String, Any?>? {
        val file = entry(resource)?.let { File(it, "lyrics.json") } ?: return null
        if (!file.isFile) return null
        return runCatching {
            val data = JSONObject(file.readText())
            val lines = data.optJSONArray("structured")
            if (lines != null) mapOf("structured" to List(lines.length(), lines::getString))
            else mapOf("text" to data.getString("text"))
        }.getOrNull()
    }

    fun artwork(source: String, key: String): File? {
        if (!key.startsWith(coverPrefix)) return null
        val entry = key.removePrefix(coverPrefix)
        if (!entry.matches(Regex("[A-Za-z0-9_-]{43}"))) return null
        return File(File(directory(source), entry), "cover").takeIf(File::isFile)
    }

    fun isArtworkKey(key: String) = key.startsWith(coverPrefix)

    fun page(source: String, client: MobileNavidrome, offset: Int, token: String?, limit: Int, query: String): Map<String, Any?> {
        require(offset in 0..100_000 && (limit == 60 || (token != null && limit == 1_000)))
        require(query.length <= 256)
        val terms = query.trim().split(Regex("\\s+")).filter(String::isNotEmpty)
        val groups = groups(source)
        val opener: (File) -> JSONObject? = { entry ->
            runCatching {
                val row = JSONObject(File(entry, "song.json").readText())
                if (terms.any { term -> listOf("title", "artist", "album").none {
                        row.optString(it).contains(term, ignoreCase = true)
                    } } || audio(entry, verify = true) == null) null else row.apply {
                    put("coverArt", if (File(entry, "cover").isFile) "$coverPrefix${entry.name}" else "")
                    put("echoGroupOnly", File(entry, "group-only").isFile)
                }
            }.getOrNull()
        }
        val group = token?.let { groups.read(it) ?: throw CloudFailure("folderMissing") }
        val ready = HashMap<String, JSONObject?>()
        val groupsRows = if (group == null && terms.isEmpty()) groups.all() else emptyList()
        val groupStatus = HashMap<String, Boolean>()
        val groupPage = groupsRows.asSequence().drop(offset).take(limit + 1).map { row ->
            val count = row.songs.count { key -> groupStatus.getOrPut(key) {
                entry(NavidromeMedia(source, key))?.let { audio(it, verify = true) } != null
            } }
            mapOf("key" to row.token, "name" to row.title, "kind" to row.kind, "remoteKey" to row.remoteKey,
                "songCount" to row.songs.size, "readyCount" to count)
        }
        val rows = if (group != null) group.songs.asSequence().mapNotNull { key ->
            ready.getOrPut(key) { entry(NavidromeMedia(source, key))?.let(opener) }
        } else directory(source).listFiles().orEmpty().asSequence()
            .filter { it.isDirectory && !it.name.startsWith(".") && (terms.isNotEmpty() || !File(it, "group-only").isFile) }
            .mapNotNull(opener).sortedWith(compareBy({ it.optString("title").lowercase() }, { it.optString("id") }))
        val page = (groupPage + rows.mapIndexedNotNull { index, row ->
            client.offlineRow(row, source, index)?.let {
                if (row.optBoolean("echoGroupOnly")) it + ("state" to "group-only") else it
            }
        }.drop((offset - groupsRows.size).coerceAtLeast(0))).take(limit + 1).toList()
        return mapOf(
            "entries" to page.take(limit), "next" to (offset + limit).takeIf { page.size > limit },
        )
    }

    suspend fun download(resource: NavidromeMedia, checkNetwork: () -> Network?, source: () -> MobileNavidrome) = changes.withLock {
        cleanupPartials(resource.source)
        download(resource, source(), standalone = true, checkNetwork)
    }

    suspend fun downloadGroup(source: String, kind: String, key: String, title: String, checkNetwork: () -> Network?,
        client: () -> MobileNavidrome,
    ): Map<String, Int> = changes.withLock {
        val server = client()
        checkNetwork()
        cleanupPartials(source)
        val songs = server.offlineSongs(kind, key)
        if (songs.isEmpty() && kind != "favorites") throw CloudFailure("folderMissing")
        checkNetwork()
        val group = groups(source).put(kind, key, title, songs)
        val saved = HashSet<String>()
        for (song in group.songs.distinct()) {
            try {
                download(NavidromeMedia(source, song), server, standalone = false, checkNetwork)
                saved.add(song)
            } catch (failure: CloudFailure) {
                if (failure.code != "folderMissing") throw failure
            }
        }
        reclaim(source)
        mapOf("ready" to group.songs.count { it in saved }, "total" to group.songs.size)
    }

    suspend fun removeGroup(source: String, token: String) = changes.withLock {
        groups(source).remove(token)
        reclaim(source)
    }

    private suspend fun download(resource: NavidromeMedia, client: MobileNavidrome, standalone: Boolean, checkNetwork: () -> Network?) {
        checkNetwork()
        val parent = directory(resource.source)
        check(parent.isDirectory || parent.mkdirs())
        val target = requireNotNull(entry(resource))
        if (audio(resource) != null) {
            if (standalone) File(target, "group-only").delete()
            return
        }
        // Keep metadata for inaccessible files so reauthorizing the directory can recover them.
        if (File(target, "audio.json").isFile) throw CloudFailure("navidromeOfflineFolder")
        val track = client.track(resource.key)
        val staging = Files.createTempDirectory(parent.toPath(), ".partial-").toFile()
        val tree = documents.folder(parent)
        var targetUri: Uri? = null
        var saved = false
        try {
            val remaining = maxBytes - root.walkTopDown().filter(File::isFile).sumOf {
                if (it.name == "audio.json") documents.size(it.parentFile!!) else it.length()
            }
            if (remaining <= 0) throw CloudFailure("navidromeOfflineFull")
            val transport = downloadClient(checkNetwork())
            val request = client.download(resource.key)
            if (tree != null) {
                val suffix = track.optString("suffix").takeIf { it.matches(Regex("[A-Za-z0-9]{1,8}")) }.orEmpty()
                val title = track.optString("title").replace(Regex("[\\p{Cntrl}/\\\\:*?\"<>|]"), "_").trim().take(80).ifEmpty { "Track" }
                val name = "$title - ${target.name.take(10)}" + suffix.takeIf(String::isNotEmpty)?.let { ".$it" }.orEmpty()
                targetUri = documents.begin(tree, resource.source, track.optString("contentType").ifBlank { "application/octet-stream" }, name)
                documents.finish(staging, tree, targetUri, 0)
            }
            val destination = targetUri
            var audioBytes = 0L
            transport.readCloud(request) { response ->
                client.checkGateway(response)
                if (!response.isSuccessful) response.cloudText()
                val body = response.body ?: throw CloudFailure("serverError")
                val type = body.contentType()
                val size = body.contentLength()
                if (size > remaining) throw CloudFailure("navidromeOfflineFull")
                if (type?.subtype in setOf("json", "xml", "html")) throw CloudFailure("serverError")
                body.byteStream().use { input ->
                    val sink = if (destination == null) FileOutputStream(File(staging, "audio")) else documents.output(destination)
                    sink.use { output ->
                        val buffer = ByteArray(128 * 1024)
                        var received = 0L
                        var nextNetworkCheck = 0L
                        while (true) {
                            val now = SystemClock.elapsedRealtime()
                            if (now >= nextNetworkCheck) {
                                checkNetwork()
                                nextNetworkCheck = now + 1000
                            }
                            val count = input.read(buffer)
                            if (count < 0) break
                            received += count
                            if (received > remaining) throw CloudFailure("navidromeOfflineFull")
                            output.write(buffer, 0, count)
                        }
                        val expected = if (size >= 0) size else track.optLong("size")
                        if (received <= 0 || (expected > 0 && received != expected)) throw CloudFailure("serverError")
                        if (output is FileOutputStream) output.fd.sync()
                        audioBytes = received
                    }
                }
            }
            checkNetwork()
            if (tree != null && destination != null) documents.finish(staging, tree, destination, audioBytes)
            File(staging, "song.json").writeText(track.toString())
            if (!standalone) File(staging, "group-only").createNewFile()
            var metadataSpace = remaining - audioBytes - File(staging, "song.json").length()
            val cover = track.optString("coverArt").takeIf(String::isNotBlank)
            if (cover != null && metadataSpace > 0) {
                optional { client.artwork(cover, 512) }?.takeIf { it.size <= metadataSpace }?.let {
                    File(staging, "cover").writeBytes(it)
                    metadataSpace -= it.size
                }
            }
            if (metadataSpace > 0) {
                val lyrics = optional { client.lyrics(resource.key, track.optString("artist"), track.optString("title")) }
                if (lyrics?.values?.any { it != null && it != "" } == true) {
                    val bytes = JSONObject(lyrics).toString().toByteArray(Charsets.UTF_8)
                    if (bytes.size <= metadataSpace) File(staging, "lyrics.json").writeBytes(bytes)
                }
            }
            Files.move(staging.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE)
            saved = true
        } finally {
            if (!saved) {
                val cleaned = runCatching { targetUri?.let { documents.discard(it, required = true) } }.isSuccess
                if (cleaned && staging.exists()) staging.deleteRecursively()
            }
        }
    }

    suspend fun remove(resource: NavidromeMedia) = changes.withLock {
        entry(resource)?.takeIf(File::exists)?.let {
            if (groups(resource.source).all().any { group -> resource.key in group.songs }) File(it, "group-only").createNewFile()
            else delete(it)
        }
    }

    suspend fun removeSource(source: String) = changes.withLock {
        directory(source).let { parent ->
            parent.listFiles().orEmpty().filter { File(it, "audio.json").isFile }.forEach { documents.remove(it) }
            if (parent.exists() && !parent.deleteRecursively()) throw CloudFailure("saveFailed")
        }
    }

    private fun reclaim(source: String) {
        val references = groups(source).all().flatMap { it.songs }.toHashSet()
        for (file in directory(source).listFiles().orEmpty()) {
            if (!File(file, "group-only").isFile) continue
            val key = NavidromeOfflineDocuments.read(File(file, "song.json"))?.optString("id")
            if (key != null && key !in references) delete(file)
        }
    }

    private fun cleanupPartials(source: String) {
        directory(source).listFiles().orEmpty().filter { it.name.startsWith(".partial-") }.forEach {
            runCatching { delete(it) }
        }
    }

    private fun delete(file: File) {
        documents.remove(file)
        if (!file.deleteRecursively()) throw CloudFailure("saveFailed")
    }

    private fun groups(source: String) = NavidromeOfflineGroups(File(directory(source), ".groups"), source)

    private fun entry(resource: NavidromeMedia): File? {
        if (!sourcePattern.matches(resource.source) || resource.key.length !in 1..4096) return null
        return File(directory(resource.source), cloudTrackId(resource.source, resource.key).substringAfterLast(':'))
    }

    private fun directory(source: String): File {
        require(sourcePattern.matches(source))
        return File(root, source)
    }

    private suspend fun <T> optional(fetch: suspend () -> T): T? = try {
        fetch()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        null
    }

    private companion object {
        const val maxBytes = 10L * 1024 * 1024 * 1024
        const val coverPrefix = "echo-offline-cover:"
        val sourcePattern = Regex("navidrome-[a-f0-9-]{36}")
    }
}
