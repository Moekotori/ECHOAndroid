package app.echo.platform

import android.content.Context
import android.net.Uri
import app.echo.android.data.TransientCueTracks
import app.echo.android.lyrics.*
import app.echo.android.model.library.*
import app.echo.android.model.lyrics.EchoLyrics
import app.echo.android.model.playback.EchoTrackRef
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.Request

/** The synthetic key distinguishes tracks in the directory, queue, history and index.
 * Only the original provider key is ever resolved to a stream. */
internal data class CloudCueKey(val source: String, val fragment: String, val number: Int,
    val startMs: Long, val endMs: Long) {
    fun uri(id: String) = cloudMediaUri(id, source) + "#" + fragment

    companion object {
        private const val prefix = "\u001eCUE1|"
        fun encode(key: String, uri: String): String {
            val fragment = uri.substringAfter('#', "")
            return if (fragment.isEmpty()) key else "$prefix$fragment|$key"
        }
        fun parse(value: String): CloudCueKey? {
            if (!value.startsWith(prefix)) return null
            val fragment = value.drop(prefix.length).substringBefore('|')
            val key = value.substringAfter('|').substringAfter('|', "")
            require(key.isNotBlank() && key.length <= 8192 && fragment.length <= 3200 && fragment.none { it in "#?/" })
            val range = requireNotNull(CueSheetPolicy.clipRangeUs("#$fragment"))
            val number = fragment.substringAfter('=').substringBefore('&').toInt()
            return CloudCueKey(key, fragment, number, range.startUs / 1000, (range.endUs ?: 0L) / 1000)
        }
    }
}

/** All remote reads go through the existing connection. No path in a CUE is opened directly. */
internal class CloudCueFiles(private val context: Context, private val library: MobileCloudLibrary) {
    private class PageContext(val companions: MutableMap<String, CloudEntry> = linkedMapOf())
    private data class Song(val name: String, val parent: PageContext)
    private val directories = object : LinkedHashMap<Pair<String, String>, Song>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Pair<String, String>, Song>?) = size > 512
    }
    private val pages = object : LinkedHashMap<Pair<String, String?>, PageContext>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Pair<String, String?>, PageContext>?) = size > 16
    }

    // Opaque IDs carry no filename. Join already authorized pages of the same
    // listing, and start a fresh snapshot when the first page is requested.
    suspend fun expand(id: String, page: CloudDirectory, folder: String?, cursor: String?): CloudDirectory {
        val parent = synchronized(directories) {
            if (cursor == null) pages.remove(id to folder)
            pages.getOrPut(id to folder) { PageContext() }
        }
        return expand(id, page, parent)
    }

    suspend fun expand(id: String, page: CloudDirectory): CloudDirectory = expand(id, page, PageContext())

    private suspend fun expand(id: String, page: CloudDirectory, parent: PageContext): CloudDirectory = withContext(Dispatchers.IO) {
        val audio = page.siblings.filter { !it.folder && !it.companionFile }.map { it.name }
        val cues = synchronized(directories) {
            for (entry in page.siblings) if (entry.companionFile && parent.companions.size < 8192) {
                parent.companions[entry.key] = entry
            }
            parent.companions.values.filter { it.name.endsWith(".cue", true) }
        }
        val pageStems = page.entries.map { it.name.substringBeforeLast('.').lowercase() }.toSet()
        val sheets = mutableMapOf<String, MutableList<CueSheet>>()
        // A slow server must not serialize a full directory of tail probes ahead of playback.
        // Keep listings usable on servers without suffix ranges. Never follow paths from a CUE.
        val remaining = AtomicInteger(24 * 1024 * 1024)
        val direct = cues.filter { it.name.substringBeforeLast('.').lowercase() in pageStems }
        val candidates = (direct + cues.take(32)).distinctBy { it.key }
        withTimeoutOrNull(6_000L) {
            for (batch in candidates.chunked(4)) {
                if (remaining.get() <= 0) break
                val parsed = batch.map { cue -> async {
                    optional {
                        val bytes = bytes(id, cue.key, CueSheetPolicy.MaxCueBytes + 1)
                        remaining.addAndGet(-bytes.size)
                        TransientCueTracks.readSheet(ByteArrayInputStream(bytes), cue.name, audio)
                    }
                } }.awaitAll()
                for (mapped in parsed.filterNotNull()) {
                    for ((name, sheet) in mapped) sheets.getOrPut(name) { mutableListOf() }.add(sheet)
                }
            }
            val images = page.entries.filter { !it.folder && it.name.endsWith(".tak", true) &&
                sheets[it.name]?.singleOrNull() == null }
            for (batch in images.chunked(4)) {
                if (remaining.get() <= 0) break
                val parsed = batch.map { item -> async {
                    item.name to optional { ape(id, item.key) { require(remaining.addAndGet(-it) >= 0) }.first }
                } }.awaitAll()
                for ((name, sheet) in parsed) if (sheet != null) sheets[name] = mutableListOf(sheet)
            }
        }
        val result = mutableListOf<CloudEntry>()
        for (entry in page.entries) {
            if (entry.folder) { result += entry; continue }
            currentCoroutineContext().ensureActive()
            synchronized(directories) { directories[id to entry.key] = Song(entry.name, parent) }
            val sheet = sheets[entry.name]?.singleOrNull()
            if (sheet == null) { result += entry; continue }
            val base = EchoTrack(cloudTrackId(id, entry.key), cloudMediaUri(id, entry.key),
                entry.name.substringBeforeLast('.'), "", mimeType = entry.mime, fileName = entry.name, source = LibrarySource.Unknown)
            val tracks = TransientCueTracks.expand(base, sheet)
            if (result.size + tracks.size > 8192) throw CloudFailure("directoryTooLarge")
            for (track in tracks) {
                val key = CloudCueKey.encode(entry.key, track.uri)
                if (key.length > 8192) throw CloudFailure("directoryTooLarge")
                result += CloudEntry(key, entry.name, false, entry.mime, track.title, track.artist, track.album, track.durationMs)
            }
        }
        CloudDirectory(result, page.next)
    }

    suspend fun lyrics(track: EchoTrackRef, priority: String): EchoLyrics? = withContext(Dispatchers.IO) {
        val uri = Uri.parse(CueSheetPolicy.playbackUri(track.uri))
        if (uri.scheme != "echo-cloud" || uri.authority != "track" || uri.pathSegments.size != 2) return@withContext null
        val (id, key) = uri.pathSegments
        val song = synchronized(directories) { directories[id to key] }
        val name = song?.name ?: Uri.decode(key.substringAfterLast('/'))
        val entries = synchronized(directories) { song?.parent?.companions?.values?.toList() }
            ?: optional { library.siblingEntries(id, key).filter { it.companionFile } }.orEmpty()
        val names = entries.groupBy { it.name }.mapNotNull { (n, files) -> files.singleOrNull()?.let { n to it.key } }.toMap()
        val candidates = LyricsSidecarNames.candidates(name, track.title, CueSheetPolicy.isCueTrackId(track.id))
        val matches = LyricsSidecarDiscovery.discover(candidates, names.keys)
        val pre = CueProgram.from(track.uri).beforeMs
        fun clipped(doc: EchoLyrics, whole: Boolean): EchoLyrics? {
            if (!whole) return LyricsContentPolicy.readable(doc)
            val value = LyricsClipPolicy.embedded(doc, track.clipStartMs, track.clipEndMs) ?: return null
            return if (pre == 0L) value else value.withUserOffset(pre)
        }
        val cache = mutableMapOf<String, EchoLyrics?>()
        var budget = 8 * 1024 * 1024
        suspend fun read(path: String?): EchoLyrics? {
            val resource = names[path] ?: return null
            if (path == null || budget <= 0) return null
            if (path in cache) return cache[path]
            val parsed = optional {
                val raw = bytes(id, resource, 2097153)
                budget -= raw.size
                if (raw.size > 2097152) return@optional null
                val text = EchoLyricsTextDecoder.decode(QrcFileDecoder.unpack(raw, path, 2097152)) ?: return@optional null
                clipped(EchoLyricsParser.parse(text, path), LyricsSidecarNames.isAudioSidecar(path, name))
            }
            cache[path] = parsed
            return parsed
        }
        val embedded = optional {
            val raw = if (name.substringAfterLast('.').lowercase() in setOf("tak", "ape", "wv", "tta"))
                ape(id, key) {}.second else TransientCueTracks.embeddedLyrics(bytes(id, key, 2 * 1024 * 1024))
            raw?.let { clipped(EchoLyricsParser.parse(it), true) }
        }
        val selected = chooseLocalLyrics(embedded, priority != "file", matches.map { it.primary }, ::read) ?: return@withContext null
        val group = matches.find { it.primary == selected.second } ?: matches.firstOrNull() ?: return@withContext selected.first
        val translations = group.translations.mapNotNull { (lang, path) -> read(path)?.let { lang to it } }.toMap()
        LyricsSidecarDiscovery.merge(selected.first, read(group.translation), read(group.romanization), translations)
    }

    private suspend fun ape(id: String, key: String, account: (Int) -> Unit): Pair<CueSheet?,String?> {
        val footer = bytes(id, key, 160, tail = true)
        account(footer.size)
        val legacy = if (footer.size >= 128 && footer.decodeToString(footer.size - 128, footer.size - 125) == "TAG") 128 else 0
        val at = footer.size - legacy - 32
        if (at < 0 || footer.decodeToString(at, at + 8) != "APETAGEX") return null to null
        val input = ByteBuffer.wrap(footer).order(ByteOrder.LITTLE_ENDIAN)
        val length = input.getInt(at + 12)
        require(length in 32..(12 * 1024 * 1024))
        val size = length + legacy + (if (input.getInt(at + 20) < 0) 32 else 0)
        if (size > footer.size) account(size)
        val raw = if (size <= footer.size) footer else bytes(id, key, size, tail = true)
        return TransientCueTracks.apeMetadata { n -> if (n in 1..raw.size) raw.copyOfRange(raw.size - n, raw.size) else null }
    }

    private suspend fun bytes(id: String, key: String, size: Int, tail: Boolean = false): ByteArray {
        val uri = Uri.parse(cloudMediaUri(id, key))
        if (id.startsWith("smb-")) {
            val source = requireNotNull(library.smbFile(uri))
            try {
                val length = minOf(size.toLong(), source.length).toInt()
                val offset = if (tail) source.length - length else 0L
                val bytes = ByteArray(length)
                var n = 0
                while (n < length) {
                    currentCoroutineContext().ensureActive()
                    val count = source.file.read(bytes, offset + n, n, length - n)
                    if (count <= 0) throw CloudFailure("network")
                    n += count
                }
                return bytes
            } finally { source.close() }
        }
        if (id.startsWith("sshfs-")) {
            val mounted = requireNotNull(library.mountedUri(uri))
            return requireNotNull(context.contentResolver.openAssetFileDescriptor(mounted, "r")).use { asset ->
                asset.createInputStream().use { stream ->
                    if (tail) {
                        val length = asset.length.takeIf { it > 0 } ?: throw CloudFailure("network")
                        stream.channel.position(asset.startOffset + (length - size).coerceAtLeast(0))
                    }
                    stream.readBounded(size)
                }
            }
        }
        val source = library.stream(uri)
        val request = Request.Builder().url(source.url).apply {
            source.headers.forEach { (key, value) -> header(key, value) }
            source.authorization?.let { header("Authorization", it) }
            header("Range", if (tail) "bytes=-$size" else "bytes=0-${size-1}")
            header("Accept-Encoding", "identity")
        }.build()
        return cloudDirectoryHttp.readCloud(request) { response ->
            if (!response.isSuccessful || tail && response.code != 206) throw CloudFailure("network")
            if (tail) {
                val range = response.header("Content-Range") ?: throw CloudFailure("network")
                val total = range.substringAfter('/').toLongOrNull() ?: throw CloudFailure("network")
                require(range.substringBefore('/').substringAfterLast('-').toLongOrNull() == total - 1)
            }
            requireNotNull(response.body).byteStream().readBounded(size)
        }
    }

    private fun java.io.InputStream.readBounded(limit: Int): ByteArray {
        val output = ByteArrayOutputStream()
        val bytes = ByteArray(8192)
        while (output.size() < limit) {
            val count = read(bytes, 0, minOf(bytes.size, limit - output.size()))
            if (count <= 0) break
            output.write(bytes, 0, count)
        }
        return output.toByteArray()
    }

    private inline fun <T> optional(block: () -> T): T? = try { block() }
        catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
}
