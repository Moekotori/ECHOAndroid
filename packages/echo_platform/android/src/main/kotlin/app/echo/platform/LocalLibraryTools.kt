package app.echo.platform

import android.content.Context
import android.content.Intent
import android.net.Uri
import app.echo.android.data.*
import app.echo.android.model.library.*
import io.flutter.plugin.common.MethodCall
import androidx.sqlite.db.SimpleSQLiteQuery
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal class LocalLibraryTools(
    private val context: Context,
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
) {
    val files = FilePlaylistStore(context, database)
    val folderRepair = FolderBatchRepair(context, repository)
    val clips = SavedTrackClipStore(context)
    private val clipWrites = kotlinx.coroutines.sync.Mutex()
    val moments = LocalMoments(database, repository, clips)
    val versions = TrackVersionsRepository(database, context)

    private suspend fun track(id: String) = requireNotNull(database.trackDao().getTrackById(id)).toEchoTrack()

    suspend fun restoreClips(incoming: List<Pair<EchoSavedTrackClip, app.echo.android.model.backup.EchoBackupTrackRef>>): Int = clipWrites.withLock {
        val existing = clips.observe("").first().associateBy { Triple(it.trackId, it.startMs, it.endMs) }.toMutableMap()
        var skipped = 0
        for ((clip, ref) in incoming) {
            if (repository.resolveBackupTrack(ref) != clip.trackId) {
                skipped++
                continue
            }
            val key = Triple(clip.trackId, clip.startMs, clip.endMs)
            val previous = existing[key]
            if (previous != null) {
                if (previous.label != clip.label) skipped++
                continue
            }
            val song = database.trackDao().getTrackById(clip.trackId)
            if (song == null || !clip.isPlayable(song.durationMs) || existing.size >= 500) {
                skipped++
                continue
            }
            if (clips.importRange(clip, song.durationMs)) existing[key] = clip else skipped++
        }
        skipped
    }

    suspend fun hide(id: String): Set<String> {
        require(track(id).source.isLocalAudioFile)
        return repository.hideTracks(listOf(id))
    }

    private suspend fun hidden(offset: Int) = withContext(Dispatchers.IO) {
        require(offset >= 0)
        database.query(SimpleSQLiteQuery(
            """SELECT trackId, title, artist, album FROM library_hidden_tracks
                ORDER BY hiddenAtEpochMs DESC, trackId LIMIT 51 OFFSET ?""", arrayOf(offset),
        )).use { c ->
            buildList {
                while (c.moveToNext()) add(mapOf("id" to c.getString(0), "title" to c.getString(1),
                    "artist" to c.getString(2), "album" to c.getString(3)))
            }
        }
    }

    suspend fun call(call: MethodCall): Any? {
        fun text(key: String) = call.argument<String>(key).orEmpty()
        fun number(key: String) = call.argument<Int>(key) ?: 0
        return when (call.method) {
            "hiddenTracks" -> hidden(number("offset"))
            "restoreHiddenTrack" -> repository.restoreHiddenTracks(listOf(text("id")))
            "restoreAllHiddenTracks" -> repository.restoreAllHiddenTracks()
            "trackRating" -> database.trackDao().getTrackById(text("id"))?.rating
            "setTrackRating" -> repository.setLocalTrackRating(text("id"), call.argument<Int>("rating"))
            "trackBookmarks" -> moments.points(text("id"), number("offset"))
            "editTrackBookmark" -> clipWrites.withLock {
                moments.editPoint(text("id"), requireNotNull(call.argument<Number>("positionMs")).toLong(),
                    call.argument("bookmarkId"), call.argument("expectedLabel"), call.argument("label"))
            }
            "trackClips" -> {
                repository.migrateLegacyBookmarkRanges()
                clips.observe(text("id")).first().map {
                    mapOf("id" to it.id, "label" to it.label, "startMs" to it.startMs, "endMs" to it.endMs)
                }
            }
            "saveTrackClip" -> clipWrites.withLock {
                val song = track(text("id"))
                require(song.source.isLocalAudioFile)
                clips.save(song.id, text("label"), requireNotNull(call.argument<Number>("startMs")).toLong(),
                    requireNotNull(call.argument<Number>("endMs")).toLong(), song.durationMs, song.title)
                null
            }
            "deleteTrackClip" -> clipWrites.withLock { clips.delete(text("id")); null }
            "searchMoments" -> moments.search(text("query"), number("offset"), number("limit"))
            "smartPlaylistRule" -> {
                val rule = database.experienceDao().rule(text("id")) ?: return null
                mapOf("artist" to rule.artist, "genre" to rule.genre, "album" to rule.album,
                    "favorite" to rule.favoriteOnly, "any" to rule.matchAny, "folder" to rule.folder,
                    "format" to rule.format, "exclude" to rule.excludeText, "rating" to rule.minimumRating,
                    "days" to rule.notPlayedDays, "yearMin" to rule.minimumYear, "yearMax" to rule.maximumYear,
                    "secondsMin" to rule.minimumDurationSeconds, "secondsMax" to rule.maximumDurationSeconds,
                    "sort" to rule.sort, "pinned" to rule.pinned)
            }
            "pinSmartPlaylist" -> repository.pinSmartPlaylistToHome(text("id"), call.argument<Boolean>("pinned") == true)
            "copyPlaylist" -> {
                val id = text("id")
                val name = text("name")
                if (FilePlaylistStore.owns(id)) files.copy(id, name).id else {
                    val ids = if (id.startsWith(EchoSmartPlaylistRule.IdPrefix)) {
                        database.trackDao().queryTracks(smartPlaylistQuery(id, 10_001)).map { it.id }
                    } else database.playlistDao().getPlaylistTrackIds(id)
                    if (ids.isEmpty()) repository.createLocalPlaylist(name)?.id
                    else repository.createOrderedLocalPlaylist(name, ids, preserveOccurrences = true)?.id
                }
            }
            "saveSmartPlaylist" -> repository.saveSmartPlaylist(call.argument<String>("id"), text("name"), EchoSmartPlaylistRule(
                artist = text("artist"), genre = text("genre"), album = text("album"),
                favoriteOnly = call.argument<Boolean>("favorite") == true,
                matchAny = call.argument<Boolean>("any") == true, folder = text("folder"),
                format = text("format"), excludeText = text("exclude"), minimumRating = number("rating"),
                notPlayedDays = number("days"), minimumYear = number("yearMin"), maximumYear = number("yearMax"),
                minimumDurationSeconds = number("secondsMin"), maximumDurationSeconds = number("secondsMax"),
                sort = EchoSmartPlaylistSort.valueOf(text("sort")),
            )).id
            "inspectFiles" -> (call.argument<String>("playlistId")?.let { repository.inspectMissingPlaylistFiles(it) }
                ?: repository.inspectLibraryFiles()).map {
                mapOf("id" to it.track.id, "title" to it.track.title, "artist" to it.track.artist, "path" to it.location)
            }
            "removeMissingPlaylistTrack" -> repository.removeMissingPlaylistTrack(text("playlistId"), text("id"))
            "repairTrack" -> {
                repository.relinkLibraryTrack(text("id"), track(text("candidate")))
                null
            }
            "trackVersions" -> {
                val group = versions.trackVersions(track(text("id")))
                group.tracks.filter { it.source.isLocalAudioFile }.map { row -> mapOf("id" to row.id, "title" to row.title, "artist" to row.artist,
                    "path" to group.locations[row.id], "rate" to row.sampleRateHz,
                    "preferred" to (row.id == group.preferredTrackId)) }
            }
            "preferVersion" -> {
                versions.setPreferredTrackVersion(track(text("id")), call.argument<String>("candidate"))
                null
            }
            else -> error("Unknown library tool")
        }
    }

    suspend fun repairDocument(id: String, uri: Uri) = withContext(Dispatchers.IO) {
        val candidate = files.readFiles(listOf(uri)).single().toEchoTrack()
        val resolver = context.contentResolver
        val acquired = resolver.persistedUriPermissions.none { it.uri == uri && it.isReadPermission }
        if (acquired) resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        try {
            repository.relinkLibraryTrack(id, candidate)
        } catch (error: Exception) {
            if (acquired) runCatching { resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            throw error
        }
    }

    suspend fun saveFilePlaylist(name: String, uris: List<Uri>, folder: Boolean, id: String?): String = withContext(Dispatchers.IO) {
        require(uris.size in 1..FilePlaylistStore.MaxEntries)
        val resolver = context.contentResolver
        val existing = resolver.persistedUriPermissions.filter { it.isReadPermission }.mapTo(hashSetOf()) { it.uri }
        val documents = if (folder) files.folderUris(uris.single()) else uris
        val rows = files.readFiles(documents)
        val readable = rows.mapTo(hashSetOf()) { it.contentUri }
        val grants = if (folder) uris else uris.distinct().filter { it.toString() in readable }
        val persisted = resolver.persistedUriPermissions.mapTo(hashSetOf()) { it.uri }
        // Match the legacy SAF budget, leaving room for other library permissions.
        if (grants.count { it !in persisted } > (96 - persisted.size).coerceAtLeast(0))
            throw LibraryFailure("fileGrantLimit", "Select a folder to use one persistent grant")
        val acquired = mutableListOf<Uri>()
        try {
            for (uri in grants) {
                if (uri !in existing) {
                    resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    acquired += uri
                }
            }
            if (id == null) files.createFromTracks(name, rows).id else {
                files.add(id, rows)
                id
            }
        } catch (error: Exception) {
            acquired.forEach { runCatching { resolver.releasePersistableUriPermission(it, Intent.FLAG_GRANT_READ_URI_PERMISSION) } }
            throw error
        }
    }
}
