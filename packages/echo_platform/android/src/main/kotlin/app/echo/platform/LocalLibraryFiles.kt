package app.echo.platform

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.OpenableColumns
import androidx.room.withTransaction
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.FilePlaylistStore
import app.echo.android.data.backupPreview
import app.echo.android.data.createOrderedLocalPlaylist
import app.echo.android.data.exportPlaylistFile
import app.echo.android.data.LibraryPlaylistEntity
import app.echo.android.data.LibraryPlaylistTrackEntity
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.exportBackupBookmarks
import app.echo.android.data.exportListeningHistory
import app.echo.android.data.preparePlaylistImport
import app.echo.android.data.restoreBackupBookmarks
import app.echo.android.data.restoreListeningHistory
import app.echo.android.model.backup.EchoBackupDocument
import app.echo.android.model.backup.EchoBackupSettings
import app.echo.android.model.library.PlaylistImportLimits
import app.echo.android.model.library.PlaylistImportCandidate
import app.echo.android.model.library.corrected
import app.echo.android.model.library.PlaylistImportPreview
import app.echo.android.model.library.EchoPlaylist
import app.echo.android.model.library.LibrarySource
import app.echo.android.model.library.PlaylistExportFormat
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.json.JSONArray

/** Portable library metadata and Android document streams. */
internal class LocalLibraryFiles(
    private val resolver: ContentResolver,
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val fileLists: FilePlaylistStore,
) {
    private data class FileList(val name: String, val documents: List<Uri>)
    private data class Backup(val document: EchoBackupDocument, val preferences: Map<String, Any>, val files: List<FileList>)
    private val writes = Mutex()
    private var backup: Backup? = null
    private var playlistSession = 0L
    private var playlist: Pair<String, PlaylistImportPreview>? = null

    suspend fun exportBackup(destination: Uri, preferences: Map<String, Any>) = writes.withLock {
        withContext(Dispatchers.IO) {
            val (document, filePlaylists) = database.withTransaction {
                val catalog = EchoBackupDocument(
                    exportedAtEpochMs = System.currentTimeMillis(),
                    playlists = repository.exportBackupPlaylists(),
                    favorites = repository.exportBackupFavorites(),
                    bookmarks = repository.exportBackupBookmarks(),
                    history = repository.exportListeningHistory(),
                )
                val playlists = database.playlistDao().getPlaylistsBySource(LibrarySource.FilePlaylist.id)
                require(playlists.size <= MAX_FILE_PLAYLISTS)
                val lists = playlists.map { list ->
                    JSONObject().put("name", list.name)
                        .put("documents", JSONArray(fileLists.readOrdered(list.id).map { it.contentUri }))
                }
                catalog to JSONArray(lists)
            }
            val result = encodeBackupPayload(document, preferences, filePlaylists)
            write(destination, result)
        }
    }

    suspend fun prepareBackup(source: Uri): Map<String, Any> = writes.withLock {
        backup = null
        val encoded = withContext(Dispatchers.IO) {
            // Document providers may return non-seekable streams. Read the signature once.
            open(source).use { readBackupPayload(it) }
        }
        val decoded = withContext(Dispatchers.Default) {
            try {
                decodeBackup(encoded)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (_: org.json.JSONException) {
                throw LibraryFailure("backupInvalid", "Invalid backup JSON")
            } catch (_: IllegalArgumentException) {
                throw LibraryFailure("backupInvalid", "Invalid backup metadata")
            }
        }
        val (document, preferences, lists) = decoded
        val preview = repository.backupPreview(document, EchoBackupSettings())
        backup = decoded
        mapOf(
            "playlists" to preview.incomingPlaylists + lists.size, "favorites" to preview.incomingFavorites,
            "history" to preview.incomingHistory, "matched" to preview.matchedTracks,
            "missing" to preview.missingTracks, "settings" to preferences.size,
        )
    }

    private fun decodeBackup(encoded: ByteArray): Backup {
        val (document, payload) = decodeBackupPayload(encoded)
        val settings = payload.optJSONObject("mobileSettings")
        val preferences = buildMap<String, Any> {
            settings?.keys()?.forEach { key ->
                val value = settings.opt(key)
                if (value is String || value is Boolean || value is Number) put(key, value)
            }
        }
        val encodedLists = payload.optJSONArray("mobileFilePlaylists") ?: JSONArray()
        require(encodedLists.length() <= MAX_FILE_PLAYLISTS)
        val lists = List(encodedLists.length()) { index ->
            val row = encodedLists.getJSONObject(index)
            val uris = row.getJSONArray("documents")
            require(uris.length() <= FilePlaylistStore.MaxEntries)
            FileList(row.getString("name"), List(uris.length()) { Uri.parse(uris.getString(it)) })
        }
        return Backup(document, preferences, lists)
    }

    suspend fun restoreBackup(): Map<String, Any> = writes.withLock {
        val (document, preferences, lists) = requireNotNull(backup)
        val files = withContext(Dispatchers.IO) {
            lists.map { list ->
                val readable = list.documents.filter { uri -> uri.scheme == "content" && canRead(uri) }
                val tracks = if (readable.isEmpty()) emptyList() else try {
                    fileLists.readFiles(readable)
                } catch (cancelled: kotlinx.coroutines.CancellationException) {
                    throw cancelled
                } catch (_: IllegalArgumentException) {
                    emptyList()
                }
                list to tracks
            }
        }
        val result = database.withTransaction {
            val catalog = repository.restoreBackupCatalog(document.playlists, document.favorites)
            val bookmarksMissing = repository.restoreBackupBookmarks(document.bookmarks)
            val history = repository.restoreListeningHistory(document.history)
            val restored = files.filter { (list, tracks) -> list.documents.isEmpty() || tracks.isNotEmpty() }
            for ((list, tracks) in restored) fileLists.restore(list.name, tracks)
            val missingFiles = files.sumOf { (list, tracks) -> list.documents.size - tracks.size }
            mapOf("playlists" to catalog.playlistsRestored + restored.size, "favorites" to catalog.favoritesRestored,
                "history" to history, "missing" to catalog.tracksMissing + bookmarksMissing + missingFiles,
                "settings" to preferences)
        }
        backup = null
        result
    }

    private fun canRead(uri: Uri): Boolean = try {
        resolver.openFileDescriptor(uri, "r")?.use { true } ?: false
    } catch (_: java.io.IOException) {
        false
    } catch (_: SecurityException) {
        false
    }

    suspend fun discardBackup() = writes.withLock { backup = null }

    suspend fun prepareM3u(source: Uri): Map<String, Any> = writes.withLock {
        playlist = null
        val (name, text) = withContext(Dispatchers.IO) {
            val name = resolver.query(source, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Playlist.m3u"
            require(name.substringAfterLast('.').lowercase() in PlaylistExportFormat.entries.map { it.extension }.toSet())
            val bytes = open(source).use { bounded(it, PlaylistImportLimits.MaxBytes) }
            name to (app.echo.android.data.decodeLegacyTagText(bytes) ?: bytes.toString(Charsets.UTF_8))
        }
        val result = repository.preparePlaylistImport(text, name)
        val label = name.substringBeforeLast('.').trim().take(80).ifBlank { "Playlist" }
        playlist = label to result
        playlistSession++
        val destinations = database.playlistDao().getPlaylistsBySource(LibrarySource.MediaStore.id)
            .filter(::editableImportTarget).sortedByDescending { it.updatedAtEpochMs }.take(1_000)
        mapOf("session" to playlistSession, "name" to label, "matched" to result.occurrences().size,
            "duplicates" to result.duplicateEntries, "total" to result.totalEntries,
            "targets" to destinations.map { mapOf("id" to it.id, "name" to it.name, "count" to it.trackCount,
                "revision" to it.updatedAtEpochMs) })
    }

    suspend fun reviewM3u(session: Long, offset: Int): List<Map<String, Any?>> = writes.withLock {
        require(session == playlistSession && offset >= 0)
        fun candidate(row: PlaylistImportCandidate) = mapOf("id" to row.id, "title" to row.title,
            "artist" to row.artist, "path" to row.location)
        requireNotNull(playlist).second.entries.drop(offset).take(40).map {
            mapOf("index" to it.index, "name" to it.name, "state" to it.match.name,
                "selected" to it.selected?.let(::candidate), "choices" to it.candidates.map(::candidate))
        }
    }

    suspend fun correctM3u(session: Long, index: Int, id: String?): Map<String, Int> = writes.withLock {
        require(session == playlistSession)
        val (name, preview) = requireNotNull(playlist)
        val candidate = id?.let {
            val row = requireNotNull(database.trackDao().getTrackById(it))
            PlaylistImportCandidate(row.id, row.title, row.artist, listOfNotNull(row.relativePath, row.fileName).joinToString("/"))
        }
        val updated = preview.corrected(index, candidate)
        playlist = name to updated
        mapOf("matched" to updated.occurrences().size, "duplicates" to updated.duplicateEntries)
    }

    suspend fun importM3u(session: Long?, mode: String, target: String?, revision: Long?): Map<String, Any> = writes.withLock {
        require(session == null || session == playlistSession)
        val (name, preview) = requireNotNull(playlist)
        val incoming = preview.occurrences()
        if (incoming.isEmpty()) throw LibraryFailure("playlistNoMatches", "No library tracks matched")
        val result = database.withTransaction {
            val dao = database.playlistDao()
            val unique = incoming.distinct()
            val valid = unique.chunked(400).sumOf { database.trackDao().getTracksByIds(it).size }
            if (valid != unique.size) throw LibraryFailure("playlistChanged", "Review the missing tracks again")
            if (mode == "new") {
                val added = repository.createOrderedLocalPlaylist(name, incoming, preserveOccurrences = true)
                    ?: throw LibraryFailure("playlistNoMatches", "No library tracks matched")
                mapOf("id" to added.id, "count" to added.trackCount)
            } else {
                require(mode == "append" || mode == "replace")
                val id = requireNotNull(target)
                val previous = dao.getPlaylist(id)
                if (previous == null || !editableImportTarget(previous) || previous.updatedAtEpochMs != revision)
                    throw LibraryFailure("playlistChanged", "The destination changed after preview")
                val ordered = if (mode == "append") dao.getPlaylistTrackIds(id) + incoming else incoming
                require(ordered.size <= 10_000) { "Playlist exceeds 10,000 tracks" }
                val now = maxOf(System.currentTimeMillis(), previous.updatedAtEpochMs + 1)
                dao.deletePlaylistTracks(id)
                ordered.mapIndexed { index, trackId -> LibraryPlaylistTrackEntity(id, trackId, index) }
                    .chunked(500).forEach { dao.insertPlaylistTracks(it) }
                dao.refreshMembershipSummary(id, now)
                mapOf("id" to id, "count" to ordered.size)
            }
        }
        playlist = null
        result
    }

    private fun PlaylistImportPreview.occurrences() = entries.mapNotNull { it.selected?.id }

    private fun editableImportTarget(row: LibraryPlaylistEntity): Boolean =
        row.source == LibrarySource.MediaStore.id && EchoPlaylist(row.id, row.name, source = row.source).canEdit

    suspend fun discardPlaylist(session: Long?) = writes.withLock { if (session == null || session == playlistSession) playlist = null }

    suspend fun playlistBytes(id: String, name: String, format: PlaylistExportFormat,
        ordered: List<LibraryTrackEntity>? = null): ByteArray = withContext(Dispatchers.IO) {
        requireNotNull(repository.exportPlaylistFile(id, name, format, ordered)).toByteArray(Charsets.UTF_8)
    }

    suspend fun exportPlaylist(destination: Uri, id: String, name: String, format: PlaylistExportFormat,
        ordered: List<LibraryTrackEntity>? = null) = withContext(Dispatchers.IO) {
        write(destination, playlistBytes(id, name, format, ordered))
    }

    suspend fun cover(source: Uri): ByteArray = withContext(Dispatchers.IO) {
        val bytes = open(source).use { bounded(it, COVER_BYTES) }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0 && bounds.outWidth.toLong() * bounds.outHeight <= 32_000_000)
        // The existing embedded-tag writer accepts JPEG and PNG artwork.
        require(bounds.outMimeType in setOf("image/jpeg", "image/png"))
        bytes
    }

    /**
     * App background: any image the system can decode (JPEG, PNG, WebP, HEIF on Android 9+).
     * Returned as an upright JPEG whose long edge is at most [BACKGROUND_EDGE], so Flutter
     * never decodes camera-sized originals.
     */
    suspend fun background(source: Uri): ByteArray = withContext(Dispatchers.IO) {
        val bytes = open(source).use { bounded(it, BACKGROUND_BYTES) }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw LibraryFailure("unsupportedImage", "Image could not be decoded")
        }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= BACKGROUND_EDGE) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(
            bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: throw LibraryFailure("unsupportedImage", "Image could not be decoded")
        val orientation = runCatching {
            ExifInterface(ByteArrayInputStream(bytes))
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        val scale = minOf(1f, BACKGROUND_EDGE.toFloat() / maxOf(decoded.width, decoded.height))
        val matrix = Matrix().apply {
            postScale(scale, scale)
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> postRotate(270f)
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> postScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> postScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> { postRotate(90f); postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_TRANSVERSE -> { postRotate(270f); postScale(-1f, 1f) }
            }
        }
        val upright = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
        if (upright !== decoded) decoded.recycle()
        try {
            ByteArrayOutputStream().also { upright.compress(Bitmap.CompressFormat.JPEG, 92, it) }.toByteArray()
        } finally {
            upright.recycle()
        }
    }

    private fun open(uri: Uri): InputStream =
        resolver.openInputStream(uri) ?: throw LibraryFailure("documentUnavailable", "Document could not be opened")

    private fun write(uri: Uri, bytes: ByteArray) {
        val stream = resolver.openOutputStream(uri, "wt")
            ?: throw LibraryFailure("documentUnavailable", "Document could not be written")
        stream.use { it.write(bytes) }
    }

    private suspend fun bounded(input: InputStream, limit: Int): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            currentCoroutineContext().ensureActive()
            val count = input.read(buffer)
            if (count < 0) return output.toByteArray()
            require(count > 0 && output.size() <= limit - count)
            output.write(buffer, 0, count)
        }
    }

    private companion object {
        const val COVER_BYTES = 8 * 1024 * 1024
        const val BACKGROUND_BYTES = 48 * 1024 * 1024
        const val BACKGROUND_EDGE = 2560
    }
}
