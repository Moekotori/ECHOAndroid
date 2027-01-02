package app.echo.platform

import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.provider.OpenableColumns
import android.util.AtomicFile
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.lyrics.EchoLyricsSearchRequest
import app.echo.android.lyrics.OnlineLyricsResolver
import app.echo.android.lyrics.OnlineLyricsCachePolicy
import app.echo.android.lyrics.EchoLyricsJson
import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.lyrics.ImportedLyricsStore
import app.echo.android.lyrics.EchoLyricsTextDecoder
import app.echo.android.lyrics.LocalLyricsSidecarReader
import app.echo.android.lyrics.LyricsClipPolicy
import app.echo.android.lyrics.LyricsSidecarDiscovery
import app.echo.android.lyrics.LyricsSidecarNames
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.library.CueProgram
import app.echo.android.lyrics.withUserOffset
import app.echo.android.lyrics.LyricsContentPolicy
import app.echo.android.model.lyrics.EchoLyricWord
import kotlin.math.roundToLong
import app.echo.android.model.lyrics.EchoLyrics
import app.echo.android.plugin.PluginLyricsCandidate
import app.echo.android.plugin.PluginLyricsRequest
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import org.json.JSONObject
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

internal class LocalTrackLyrics(
    private val context: Context,
    private val readEmbedded: suspend (String) -> String?,
) {
    val folder = LocalLyricsFolder(context)
    private val resolver = context.contentResolver
    private val selections = ImportedLyricsStore(context.applicationContext)
    private val calibration = context.getSharedPreferences("echo-lyric-calibration", Context.MODE_PRIVATE)

    fun timingCalibration(id: String): Map<String, Long>? {
        val fields = calibration.getString(id, null)?.split(',')?.mapNotNull(String::toLongOrNull) ?: return null
        if (fields.size != 4) return null
        return calibrationKeys.zip(fields).toMap()
    }

    suspend fun setTimingCalibration(id: String, values: Map<String, Any?>?) = withContext(Dispatchers.IO) {
        editLock.withLock { writeTiming(id, values) }
    }

    private fun writeTiming(id: String, values: Map<String, Any?>?) {
        val editor: SharedPreferences.Editor = calibration.edit()
        if (values == null) {
            editor.remove(id)
        } else {
            val times = calibrationKeys.map { requireNotNull((values[it] as? Number)?.toLong()) }
            require(times[0] >= 0 && times[1] > times[0] && times[3] > times[2])
            editor.putString(id, times.joinToString(","))
        }
        check(editor.commit()) { "Unable to save lyric calibration" }
    }

    private val calibrationKeys = listOf("lyricStart", "lyricEnd", "audioStart", "audioEnd")
    @Volatile var sharedPriority: String = "embedded"

    suspend fun selection(trackId: String, reportReadFailure: Boolean = false): Map<String, Any?>? = withContext(Dispatchers.IO) {
        val saved = selections.readSaved(trackId, selected = true, reportReadFailure = reportReadFailure)
        if (saved != null) {
            return@withContext mapOf("name" to "Lyrics.json", "text" to EchoLyricsJson.encode(saved),
                "preview" to saved.toChannel(), "lossy" to false)
        }
        selections.lyricsUriForTrack(trackId)?.let { uri ->
            try {
                readPicked(uri)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                if (reportReadFailure) throw error
                null
            }
        }
    }

    private val editLock = Mutex()

    suspend fun backupSelections(lookup: suspend (Set<String>) -> Map<String, String>) = editLock.withLock {
        val rows = selections.selectedForBackup(lookup).toMutableMap()
        for (id in calibration.all.keys) {
            if (timingCalibration(id) != null && id !in rows) rows[id] = null to selections.lyricsOffsetForTrack(id)
        }
        require(rows.size <= 10_000)
        val bindings = selections.inspectionBindings()
        var total = 0L
        rows.mapValues { (id, value) ->
            val document = value.first ?: if (id in bindings) {
                selectedForSharing(id)?.let(EchoLyricsJson::encode)
            } else null
            total += document?.toByteArray()?.size ?: 0
            require(total <= 16L * 1024 * 1024)
            document to value.second
        }
    }

    private fun compatibleTiming(id: String, times: Map<String, Long>?, duration: Long, offset: Long): Boolean {
        if (times == null) return true
        val (start, end, first, last) = calibrationKeys.map { times.getValue(it) }
        if (start < 0 || end <= start || end > Int.MAX_VALUE || first < -offset || last <= first ||
            last > Int.MAX_VALUE || (duration > 0 && last + offset > duration)) return false
        return timingCalibration(id)?.let { it == times } ?: true
    }

    suspend fun canRestoreSelection(id: String, document: String?, offset: Long,
        times: Map<String, Long>? = null, duration: Long = 0): Boolean = editLock.withLock {
        compatibleTiming(id, times, duration, offset) && selectionCompatible(id, document, offset)
    }

    private suspend fun selectionCompatible(id: String, document: String?, offset: Long): Boolean {
        val current = selections.readSaved(id, true, touchLastAccess = false, reportReadFailure = true)
        val existingOffset = selections.lyricsOffsetForTrack(id)
        if (existingOffset != 0L && existingOffset != offset) return false
        if (document == null) return true
        val incoming = EchoLyricsJson.decode(document)
        if (current != null) return current == incoming
        return selections.lyricsUriForTrack(id) == null
    }

    // A song may have been edited between opening the preview and tapping Restore.
    suspend fun restoreSelection(id: String, document: String?, offset: Long,
        times: Map<String, Long>? = null, duration: Long = 0): Boolean = editLock.withLock {
        if (!compatibleTiming(id, times, duration, offset)) return@withLock false
        if (!restoreLyrics(id, document, offset)) return@withLock false
        if (times != null && timingCalibration(id) == null) writeTiming(id, times)
        true
    }

    private suspend fun restoreLyrics(id: String, document: String?, offset: Long): Boolean {
        val current = selections.readSaved(id, true, touchLastAccess = false, reportReadFailure = true)
        val existingOffset = selections.lyricsOffsetForTrack(id)
        if (existingOffset != 0L && existingOffset != offset) return false
        if (document != null) {
            val incoming = EchoLyricsJson.decode(document)
            if ((current != null && current != incoming) || (current == null && selections.lyricsUriForTrack(id) != null)) {
                return false
            }
            if (current == null) selections.save(id, incoming, selected = true)
        }
        if (offset != existingOffset) selections.setLyricsOffsetIfUnchanged(id, existingOffset, offset)
        return true
    }

    // 单独保留每首歌最近一次手动编辑前的选用版本。自动歌词仍由原来的来源提供。
    private fun previousFile(id: String): AtomicFile {
        val key = MessageDigest.getInstance("SHA-256").digest(id.toByteArray()).joinToString("") { "%02x".format(it) }
        return AtomicFile(File(context.noBackupFilesDir, "lyrics-previous/$key.json"))
    }

    fun hasPrevious(id: String): Boolean = previousFile(id).baseFile.isFile

    private suspend fun saveEdit(id: String, lyrics: EchoLyrics, aligned: Boolean, onlyMissing: Boolean, expectedOffset: Long?) {
        val current = selections.readSaved(id, selected = true, reportReadFailure = true)
        val binding = if (current == null) selections.lyricsUriForTrack(id) else null
        val oldOffset = if (aligned || onlyMissing) selections.lyricsOffsetForTrack(id) else null
        val oldTiming = timingCalibration(id)
        if (onlyMissing && (current != null || binding != null || oldTiming != null || (oldOffset ?: 0L) != 0L) ||
            expectedOffset != null && oldOffset != expectedOffset) {
            throw LibraryFailure("lyricsChanged", "Lyrics changed after preview")
        }
        val snapshot = JSONObject().apply {
            put("version", 1)
            if (current != null) put("lyrics", JSONObject(EchoLyricsJson.encode(current)))
            else binding?.let { put("binding", it.toString()) }
            oldTiming?.let { put("calibration", JSONObject(it)) }
            oldOffset?.let { put("beforeAlignmentOffset", it) }
        }.toString().toByteArray()
        require(snapshot.size <= MAX_LYRICS_BYTES + 8192)
        val file = previousFile(id)
        file.baseFile.parentFile?.mkdirs()
        val output = file.startWrite()
        var resetOffset = false
        var resetTiming = false
        try {
            output.write(snapshot)
            // 新选用歌词写入失败时回滚暂存文件，仍可恢复上次成功编辑前的版本。
            output.fd.sync()
            // Generated times already refer to the audio. Remove the old correction once.
            if (oldOffset != null && oldOffset != 0L) {
                selections.setLyricsOffsetIfUnchanged(id, oldOffset, 0L)
                resetOffset = true
            }
            if (aligned && oldTiming != null) {
                writeTiming(id, null)
                resetTiming = true
            }
            selections.save(id, lyrics, selected = true)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            withContext(kotlinx.coroutines.NonCancellable) {
                if (resetOffset) runCatching { selections.setLyricsOffsetIfUnchanged(id, 0L, requireNotNull(oldOffset)) }
                if (resetTiming) writeTiming(id, oldTiming)
            }
            throw error
        }
    }

    suspend fun restorePrevious(id: String) = withContext(Dispatchers.IO) {
        editLock.withLock {
            val file = previousFile(id)
            require(file.baseFile.length() <= MAX_LYRICS_BYTES + 8192)
            val snapshot = JSONObject(file.readFully().toString(Charsets.UTF_8))
            require(snapshot.getInt("version") == 1)
            val calibration = snapshot.optJSONObject("calibration")?.let { saved ->
                calibrationKeys.associateWith { saved.getLong(it) }
            }
            val original = snapshot.optJSONObject("lyrics")?.let { EchoLyricsJson.decode(it.toString()) }
            if (original != null) {
                selections.save(id, original, selected = true)
            } else {
                selections.unbindLyrics(id)
                if (snapshot.has("binding")) selections.bindLyrics(id, Uri.parse(snapshot.getString("binding")))
            }
            writeTiming(id, calibration)
            // Respect a later manual correction or an offset synced from another device.
            if (snapshot.has("beforeAlignmentOffset") && selections.lyricsOffsetForTrack(id) == 0L) {
                selections.setLyricsOffsetIfUnchanged(id, 0L, snapshot.getLong("beforeAlignmentOffset"))
            }
            file.delete()
        }
    }

    suspend fun previewDisc(row: LibraryTrackEntity, text: String, name: String?) = withContext(Dispatchers.Default) {
        require(text.length <= MAX_LYRICS_BYTES && (name == null || name.length <= 512))
        row.clipLyrics(parse(text, name), true)?.toChannel()
    }

    suspend fun saveSelection(row: LibraryTrackEntity, text: String, name: String?, edited: Boolean = false,
        wholeFile: Boolean? = null, aligned: Boolean = false, onlyMissing: Boolean = false,
        expectedOffset: Long? = null) = withContext(Dispatchers.IO) {
        require(name == null || name.length <= 512)
        val trackId = row.id
        val parsed = parse(text, name)
        val lyrics = if (!edited && (wholeFile ?: LyricsSidecarNames.isAudioSidecar(name, row.fileName))) {
            row.clipLyrics(parsed, true) ?: throw LibraryFailure("invalidLyrics", "No lyrics in this track range")
        } else parsed
        if (lyrics.lines.none { it.text.isNotBlank() }) {
            throw LibraryFailure("invalidLyrics", "The lyrics contain no text")
        }
        editLock.withLock {
            if (edited) {
                saveEdit(trackId, lyrics, aligned, onlyMissing, expectedOffset)
            } else {
                selections.save(trackId, lyrics, selected = true)
                previousFile(trackId).delete()
            }
            val calibration = timingCalibration(trackId)
            if (!edited || calibration != null && listOf("lyricStart", "lyricEnd").any { key ->
                    val anchor = calibration.getValue(key)
                    lyrics.lines.none { !it.isBackground && it.startMs in (anchor - 1)..(anchor + 1) }
                }) {
                writeTiming(trackId, null)
            }
        }
    }

    suspend fun clearSelection(trackId: String) = withContext(Dispatchers.IO) {
        editLock.withLock {
            selections.unbindLyrics(trackId)
            writeTiming(trackId, null)
            previousFile(trackId).delete()
        }
    }

    suspend fun setOffset(trackId: String, offsetMs: Long) {
        require(offsetMs in -30000L..30000L)
        editLock.withLock { selections.setLyricsOffset(trackId, offsetMs) }
    }

    suspend fun search(
        request: EchoLyricsSearchRequest,
        searchPlugins: suspend (PluginLyricsRequest) -> List<PluginLyricsCandidate>,
    ): List<Map<String, Any?>> = withContext(Dispatchers.IO) {
        val job = currentCoroutineContext()
        val plugins = async {
            val query = PluginLyricsRequest(request.title, request.artist, request.album.orEmpty(), request.durationMs)
            val candidates = try {
                searchPlugins(query)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                emptyList()
            }
            candidates.mapNotNull { candidate ->
                val lyrics = try {
                    EchoLyricsParser.parse(candidate.text, sourceLabel = candidate.providerName)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    null
                }
                lyrics?.takeIf { it.lines.any { line -> line.text.isNotBlank() } }?.asCandidate(
                    candidate.title, candidate.artist, candidate.album, candidate.durationMs,
                )
            }
        }
        var failure: IOException? = null
        val builtIn = try {
            OnlineLyricsResolver.forManualSearch().searchManually(request) { job.ensureActive() }.map { candidate ->
                candidate.lyrics.asCandidate(candidate.title, candidate.artist, candidate.album, candidate.durationMs)
            }
        } catch (error: IOException) {
            failure = error
            emptyList()
        }
        val results = builtIn + plugins.await()
        if (results.isEmpty() && failure != null) {
            throw LibraryFailure("lyricsNetworkUnavailable", "A lyrics source is unavailable")
        }
        results
    }

    suspend fun online(row: LibraryTrackEntity, allowNetwork: Boolean): Map<String, Any?>? = withContext(Dispatchers.IO) {
        val request = row.lyricsRequest()
        readCached(row)?.let { return@withContext it.toChannel() }
        if (!allowNetwork) return@withContext null
        val lyrics = resolveOnline(request) ?: return@withContext null
        val stamped = OnlineLyricsCachePolicy.stamp(lyrics, request)
        // A full or unwritable cache must never suppress playback lyrics.
        runCatching { selections.save(row.id, stamped, selected = false) }
        lyrics.toChannel()
    }

    fun readCached(row: LibraryTrackEntity, touchLastAccess: Boolean = true): EchoLyrics? =
        selections.readSaved(row.id, selected = false, touchLastAccess = touchLastAccess)
            ?.takeIf { OnlineLyricsCachePolicy.matches(it, row.lyricsRequest()) }

    suspend fun selectedForSharing(trackId: String): EchoLyrics? = withContext(Dispatchers.IO) {
        selections.readSaved(trackId, selected = true, touchLastAccess = false)
            ?.let { return@withContext it }
        val imported = selection(trackId) ?: return@withContext null
        val text = imported["text"] as? String ?: return@withContext null
        try {
            parse(text, imported["name"] as? String)
        } catch (_: LibraryFailure) {
            null
        }
    }

    suspend fun onlineForMetadata(request: EchoLyricsSearchRequest): Map<String, Any?>? =
        resolveOnline(request)?.toChannel()

    private suspend fun resolveOnline(request: EchoLyricsSearchRequest): EchoLyrics? = withContext(Dispatchers.IO) {
        val job = currentCoroutineContext()
        OnlineLyricsResolver().loadForTrack(request) { job.ensureActive() }
    }

    suspend fun personalOffset(id: String): Long = selections.lyricsOffsetForTrack(id)

    fun calibrated(id: String, lyrics: EchoLyrics): EchoLyrics {
        val times = timingCalibration(id) ?: return lyrics
        val (start, end, first, last) = calibrationKeys.map(times::getValue)
        if (end <= start || last <= first || listOf(start, end).any { anchor ->
            lyrics.lines.none { !it.isBackground && it.startMs >= 0 && it.startMs in (anchor - 1)..(anchor + 1) }
        }) return lyrics
        val scale = (last - first).toDouble() / (end - start)
        fun time(t: Long): Long = first + ((t - start) * scale).roundToLong()
        fun word(w: EchoLyricWord) = w.copy(startMs = time(w.startMs).coerceAtLeast(0), endMs = w.endMs?.let { time(it).coerceAtLeast(0) })
        return lyrics.copy(lines = lyrics.lines.map { line ->
            if (line.startMs < 0) line else line.copy(startMs = time(line.startMs).coerceAtLeast(0),
                endMs = line.endMs?.let { time(it).coerceAtLeast(0) }, words = line.words.map(::word),
                romanizationWords = line.romanizationWords.map(::word))
        })
    }

    suspend fun hasPersonalLyrics(id: String) = withContext(Dispatchers.IO) {
        timingCalibration(id) != null || selections.lyricsOffsetForTrack(id) != 0L ||
            selections.lyricsUriForTrack(id) != null ||
            selections.readSaved(id, selected = true, touchLastAccess = false) != null
    }

    suspend fun resolvedForPlayback(row: LibraryTrackEntity): EchoLyrics? {
        LyricsContentPolicy.readable(selectedForSharing(row.id))?.let { return it }
        val cached = LyricsContentPolicy.readable(readCached(row, touchLastAccess = false))
        if (sharedPriority == "online" && cached != null) return cached
        val local = resolvedLocal(row)
        return if (local?.isSynced == true) local else cached ?: local
    }

    /** The shared player and offline index use the same decoder and clipping as the handset. */
    suspend fun resolvedLocal(row: LibraryTrackEntity, attachments: Map<String, Uri> = emptyMap()): EchoLyrics? = withContext(Dispatchers.IO) {
        val job = currentCoroutineContext()
        val audio = audioUri(row)
        val (snapshot, files) = discover(row, audio, attachments) { job.ensureActive() }
        suspend fun read(path: String?): EchoLyrics? {
            if (path == null || path !in files) return null
            val uri = snapshot.files[path] ?: return null
            return try {
                val text = decodedDocument(uri, path).text
                row.clipLyrics(parse(text, path), LyricsSidecarNames.isAudioSidecar(path, row.fileName))
            } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
        }
        val embedded = try {
            readEmbedded(audio.toString())?.let { row.clipLyrics(parse(it, "Embedded"), true) }
        } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
        val primaries = files.values.filter { it["role"] == "primary" }
        val first = sharedPriority != "file"
        val main = chooseLocalLyrics(embedded, first, primaries.map { it["path"] as String }, ::read)
            ?: return@withContext null
        val group = files[main.second] ?: primaries.firstOrNull()
        if (group == null) return@withContext main.first
        val versions = mutableMapOf<String, EchoLyrics>()
        for ((lang, path) in group["translations"] as? Map<*, *> ?: emptyMap<Any, Any>()) {
            if (lang is String && path is String) read(path)?.let { versions[lang] = it }
        }
        LyricsSidecarDiscovery.merge(main.first, read(group["translationPath"] as? String),
            read(group["romanizationPath"] as? String), versions)
    }

    suspend fun sources(row: LibraryTrackEntity): Map<String, Any?> = withContext(Dispatchers.IO) {
        val job = currentCoroutineContext()
        val audio = audioUri(row)
        val (snapshot, files) = discover(row, audio) { job.ensureActive() }
        var embeddedReadFailed = false
        val embedded = try {
            val text = readEmbedded(audio.toString())
            text?.let {
                document(it, "Embedded", null) { parsed ->
                    row.clipLyrics(parsed, true)
                }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            embeddedReadFailed = true
            null
        }
        mapOf("embedded" to embedded, "embeddedReadFailed" to embeddedReadFailed,
            "files" to files.values.toList(), "directoryComplete" to snapshot.complete)
    }

    suspend fun readSidecar(row: LibraryTrackEntity, path: String): Map<String, Any?> = withContext(Dispatchers.IO) {
        val job = currentCoroutineContext()
        val (snapshot, files) = discover(row, audioUri(row)) { job.ensureActive() }
        val uri = snapshot.files[path]?.takeIf { path in files }
            ?: throw LibraryFailure("lyricsFileMissing", "The lyrics file is no longer listed for this song")
        readDocument(uri, path) { parsed ->
            row.clipLyrics(parsed, LyricsSidecarNames.isAudioSidecar(path, row.fileName))
        }
    }

    suspend fun readPicked(uri: Uri): Map<String, Any?> = withContext(Dispatchers.IO) {
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Lyrics"
        readDocument(uri, name)
    }

    suspend fun preview(text: String, fileName: String?): Map<String, Any?> = withContext(Dispatchers.Default) {
        require(text.length <= MAX_LYRICS_BYTES && (fileName == null || fileName.length <= 512))
        parse(text, fileName).toChannel()
    }

    private fun discover(
        row: LibraryTrackEntity,
        audio: Uri,
        attachments: Map<String, Uri> = emptyMap(),
        checkActive: () -> Unit,
    ): Pair<LocalLyricsSidecarReader.Snapshot, Map<String, Map<String, Any?>>> {
        val local = try {
            LocalLyricsSidecarReader(context, checkActive).list(row, audio)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            LocalLyricsSidecarReader.Snapshot(emptyMap(), false)
        }
        val snapshot = if (attachments.isEmpty()) local else local.copy(files = local.files + attachments)
        val clipped = !LyricsClipPolicy.canMirrorToWholeFile(row.id, row.clipStartMs, row.clipEndMs)
        val candidates = LyricsSidecarNames.candidates(row.fileName ?: audio.lastPathSegment, row.title, clipped)
        val additional = folder.matches(candidates, listOfNotNull(row.fileName, row.fileName?.substringBeforeLast('.'), row.title))
        val matched = LyricsSidecarDiscovery.discover(candidates, snapshot.files.keys, snapshot.complete) +
            additional?.second.orEmpty()
        val files = buildMap {
            for (file in matched) {
                put(file.primary, mapOf("path" to file.primary, "role" to "primary",
                    "translationPath" to file.translation, "romanizationPath" to file.romanization,
                    "translations" to file.translations))
                file.translation?.let { putIfAbsent(it, mapOf("path" to it, "role" to "translation")) }
                file.romanization?.let { putIfAbsent(it, mapOf("path" to it, "role" to "romanization")) }
                for (path in file.translations.values) putIfAbsent(path, mapOf("path" to path, "role" to "translation"))
            }
        }
        val combined = if (additional == null) snapshot else snapshot.copy(files = snapshot.files + additional.first)
        return combined to files
    }

    private suspend fun readDocument(
        uri: Uri,
        name: String,
        adapt: (EchoLyrics) -> EchoLyrics? = { it },
    ): Map<String, Any?> {
        val decoded = decodedDocument(uri, name)
        return document(decoded.text, name, decoded, adapt)
    }

    private suspend fun decodedDocument(uri: Uri, name: String): EchoLyricsTextDecoder.Result {
        val job = currentCoroutineContext()
        val bytes = try {
            resolver.openInputStream(uri)?.use { input ->
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    job.ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    if (count == 0 || out.size() + count > MAX_LYRICS_BYTES) {
                        throw LibraryFailure("lyricsTooLarge", "The lyrics file exceeds 2 MiB")
                    }
                    out.write(buffer, 0, count)
                }
                out.toByteArray()
            } ?: throw IOException("Could not open lyrics")
        } catch (_: IOException) {
            throw LibraryFailure("lyricsFileUnavailable", "The lyrics file could not be read")
        }
        val unpacked = try {
            QrcFileDecoder.unpack(bytes, name, MAX_LYRICS_BYTES)
        } catch (_: IllegalArgumentException) {
            throw LibraryFailure("invalidLyrics", "The encrypted QRC lyrics could not be decoded")
        } catch (_: IOException) {
            throw LibraryFailure("invalidLyrics", "The encrypted QRC lyrics could not be decoded")
        }
        return EchoLyricsTextDecoder.decodeResult(unpacked)
            ?: throw LibraryFailure("lyricsEncoding", "The lyrics file could not be decoded")
    }

    private fun document(
        text: String,
        name: String,
        decoded: EchoLyricsTextDecoder.Result?,
        adapt: (EchoLyrics) -> EchoLyrics?,
    ): Map<String, Any?> {
        val parsed = try { adapt(parse(text, name)) } catch (_: LibraryFailure) { null }
        return mapOf("text" to text, "name" to name, "preview" to parsed?.toChannel(),
            "encoding" to decoded?.charset, "lossy" to (decoded?.lossy == true))
    }

    private fun parse(text: String, name: String?): EchoLyrics = try {
        EchoLyricsParser.parse(text, name)
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        throw LibraryFailure("invalidLyrics", "The lyrics format could not be parsed")
    }

    private fun audioUri(row: LibraryTrackEntity) = Uri.parse(CueSheetPolicy.playbackUri(row.contentUri))

    private companion object {
        const val MAX_LYRICS_BYTES = 2 * 1024 * 1024
    }
}

private fun LibraryTrackEntity.clipLyrics(value: EchoLyrics, whole: Boolean): EchoLyrics? {
    if (!whole) return LyricsContentPolicy.readable(value)
    val clipped = LyricsClipPolicy.embedded(value, clipStartMs, clipEndMs) ?: return null
    val delay = CueProgram.from(contentUri).beforeMs
    return if (delay == 0L) clipped else clipped.withUserOffset(delay)
}

internal fun LibraryTrackEntity.lyricsRequest() =
    EchoLyricsSearchRequest(title, artist, album, durationMs)

private fun EchoLyrics.asCandidate(title: String, artist: String, album: String?, durationMs: Long) =
    mapOf("name" to "Lyrics.json", "text" to EchoLyricsJson.encode(this), "preview" to toChannel(),
        "lossy" to false, "title" to title, "artist" to artist, "album" to album,
        "durationMs" to durationMs, "source" to sourceLabel)

internal fun EchoLyrics.toChannel(): Map<String, Any?> = mapOf(
    "format" to format.name.replaceFirstChar(Char::lowercaseChar), "synced" to isSynced,
    "offsetMs" to offsetMs, "metadata" to metadata,
    "lines" to lines.map { line ->
        mapOf("startMs" to line.startMs.takeIf { it >= 0 }, "endMs" to line.endMs, "text" to line.text,
            "translation" to line.translation, "romanization" to line.romanization, "kana" to line.kana,
            "speaker" to line.speaker, "speakerId" to line.speakerId, "background" to line.isBackground,
            "romanizationWords" to line.romanizationWords.map { mapOf("startMs" to it.startMs, "endMs" to it.endMs, "text" to it.text) },
            "words" to line.words.map { mapOf("startMs" to it.startMs, "endMs" to it.endMs, "text" to it.text) },
            "alternateTexts" to line.alternateTexts.map {
                mapOf("role" to it.role, "text" to it.text, "language" to it.language)
            })
    },
)
