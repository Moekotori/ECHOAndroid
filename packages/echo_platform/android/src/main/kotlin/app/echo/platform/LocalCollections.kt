package app.echo.platform

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.EchoSharedLocalCatalog
import app.echo.android.data.EchoSharedLocalLibrary
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.ListeningHistoryRepository
import app.echo.android.data.escapeSqlLikeArgument
import app.echo.android.data.setPlaylistArtwork
import app.echo.android.model.library.PlaylistTrackOrder
import app.echo.android.model.library.PlaylistTrackSort
import app.echo.android.model.connect.EchoPhoneCatalogQuery
import io.flutter.plugin.common.MethodCall
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal class LocalCollections(
    private val context: Context,
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val filePlaylists: app.echo.android.data.FilePlaylistStore,
) {
    private val catalog = EchoSharedLocalCatalog(database)
    private val folders = LocalFolderCatalog(database)
    private val local = EchoSharedLocalLibrary(database)
    private val history = ListeningHistoryRepository(database)
    private val listening = LocalListeningReport(database)
    private val recorder = LocalListeningRecorder(local, history, repository, MobileCloudLibrary.get(context))
    private val members = LocalPlaylistMembers(database, repository)

    val homeChanges = database.invalidationTracker.createFlow("library_tracks", "library_hidden_tracks", "library_play_events", "library_playback_stats", "library_favorites", "library_smart_rules", "library_playlists")
    private val artworkIo = Dispatchers.IO.limitedParallelism(2)

    fun startHistory() = recorder.start()

    suspend fun folderPosition(folder: String, trackId: String) = folders.position(folder, trackId)

    suspend fun call(call: MethodCall): Any? = when (call.method) {
        "collection" -> {
            val kind = requireNotNull(call.argument<String>("kind"))
            val number = call.argument<Int>("page") ?: 1
            val query = call.argument<String>("query").orEmpty().trim().take(256)
            val parent = call.argument<String>("parentKind")
            val parentId = call.argument<String>("parentId")
            require(number in 1..100_000)
            val browse = call.argument<Map<String, Any?>>("collectionBrowse")?.let(::localBrowseOptions)
            val playlist = if (kind == "songs" && parent == "playlist" && parentId != null) {
                members.page(parentId, query, browse, number)
            } else null
            when {
                playlist != null -> trackPage(playlist.rows.map { it.second } to playlist.total,
                    playlist.rows.map { it.first }, playlist.revision)
                parent == "playlist" && parentId != null && app.echo.android.data.FilePlaylistStore.owns(parentId) ->
                    trackPage(filePage(parentId, number, query, browse))
                browse != null -> trackPage(catalog.browsedTracks(
                    kind, number, query, parent, parentId, browse.sort, browse.filter,
                ))
                kind in setOf("folders", "artists") && parent == null -> folders.groups(
                    kind, number, query, call.argument<String>("groupSort") ?: "name", call.argument<Boolean>("descending") == true,
                    call.argument<Map<String, Any?>>("groupFilter")?.let { localBrowseOptions(it + ("sort" to "Title")).filter },
                )
                kind == "songs" && parent == "folder" -> trackPage(folders.tracks(number, query, requireNotNull(parentId)))
                kind in homeKinds && parent == null && parentId == null -> trackPage(homeTracks(kind, number, query))
                else -> page(EchoPhoneCatalogQuery(kind, number, query, parent, parentId),
                    call.argument<String>("groupSort") ?: "name", call.argument<Boolean>("descending") == true)
            }
        }
        "homeFeed" -> homeFeed()
        "pinnedPlaylists" -> pinnedPlaylists()
        "monthlyListeningRecap" -> listening.monthlyRecap(requireNotNull(call.argument<Int>("monthsAgo")))
        "listeningReport" -> listening.report(requireNotNull(call.argument<String>("range")))
        "listeningRanking" -> listening.ranking(
            requireNotNull(call.argument<String>("range")),
            requireNotNull(call.argument<String>("kind")),
            call.argument<String>("order") ?: "plays",
            call.argument<Int>("limit") ?: 10,
        )
        "isFavorite" -> database.playlistDao().isFavorite(requireNotNull(call.argument<String>("trackId")))
        "playlistTargets" -> members.targets(call.argument<List<String>>("trackIds").orEmpty())
        "playlistContains" -> members.contained(
            requireNotNull(call.argument<String>("id")), call.argument<List<String>>("trackIds").orEmpty(),
        )
        "collectionChange" -> change(call)
        "artwork" -> artwork(requireNotNull(call.argument<String>("id")), call.argument<Int>("size") ?: 192)
        else -> error("Unknown library request")
    }

    suspend fun playlistExportOrder(id: String, query: String, options: Map<String, Any?>?, inPage: Boolean): List<LibraryTrackEntity>? {
        val browse = options?.let(::localBrowseOptions)
        val limit = 10_001
        if (app.echo.android.data.FilePlaylistStore.owns(id)) return filePage(id, 1, query, browse, limit).first
        if (browse == null) return if (inPage) database.playlistDao().listPlaylistTracksForBrowse(id, limit, 0) else null
        members.page(id, query, browse, 1, limit)?.let { return it.rows.map { row -> row.second } }
        return database.withTransaction {
            val sorted = catalog.browsedTracks("songs", 1, query, "playlist", id, browse.sort, browse.filter, limit).first
            val occurrences = database.playlistDao().getPlaylistTrackIds(id).groupingBy { it }.eachCount()
            buildList {
                for (row in sorted) {
                    repeat(occurrences[row.id] ?: 1) { if (size < limit) add(row) }
                    if (size == limit) break
                }
            }
        }
    }

    private suspend fun filePage(id: String, page: Int, query: String, browse: LocalBrowseOptions?, pageSize: Int = 50) =
        withContext(Dispatchers.IO) {
            val rows = if (browse == null) filePlaylists.readOrdered(id) else {
                val (key, descending) = when (browse.sort.name) {
                    "Title" -> PlaylistTrackSort.Title to false
                    "TitleDescending" -> PlaylistTrackSort.Title to true
                    "Artist" -> PlaylistTrackSort.Artist to false
                    "ArtistDescending" -> PlaylistTrackSort.Artist to true
                    "Album" -> PlaylistTrackSort.Album to false
                    "AlbumDescending" -> PlaylistTrackSort.Album to true
                    "DurationAscending" -> PlaylistTrackSort.Duration to false
                    "Duration" -> PlaylistTrackSort.Duration to true
                    else -> throw IllegalArgumentException("Unknown file playlist order")
                }
                filePlaylists.read(id, PlaylistTrackOrder(key, descending))
            }
            val terms = browseTerms(query)
            val filter = browse?.filter
            val formats = filter?.formats.orEmpty().mapTo(hashSetOf()) { it.name.lowercase() }
            val matches = rows.filter { row ->
                (filter?.minDurationMs?.let { row.durationMs >= it } != false) &&
                (filter?.maxDurationMs?.let { row.durationMs <= it } != false) &&
                (formats.isEmpty() || fileFormat(row) in formats) &&
                (terms.isEmpty() || listOfNotNull(row.title, row.artist, row.album, row.fileName)
                    .joinToString("\n").lowercase().let { text -> terms.all(text::contains) })
            }
            val start = ((page - 1) * pageSize).coerceAtMost(matches.size)
            matches.subList(start, (start + pageSize).coerceAtMost(matches.size)) to matches.size
        }

    private fun fileFormat(track: LibraryTrackEntity): String {
        val mime = track.mimeType.orEmpty().substringBefore(';').lowercase()
        if (mime == "audio/alac" || mime == "audio/x-alac") return "alac"
        val file = track.fileName?.takeIf { it.isNotBlank() } ?: track.contentUri
        return when (val ext = file.substringAfterLast('.', "").lowercase()) {
            "dsf", "dff" -> "dsd"
            "aif", "aifc" -> "aiff"
            "wv" -> "wavpack"
            "mp2" -> "mp3"
            "mp4", "m4b" -> "m4a"
            "wave" -> "wav"
            "oga" -> "ogg"
            "" -> mime.substringAfter('/').removePrefix("x-")
            else -> ext
        }
    }

    private suspend fun trackPage(
        page: Pair<List<LibraryTrackEntity>, Int>, memberIds: List<Long> = emptyList(), revision: Long? = null,
    ): Map<String, Any> {
        val (rows, total) = page
        return mapOf(
            "entries" to describe(rows).mapIndexed { index, track ->
                mapOf("id" to track["id"], "title" to track["title"],
                    "subtitle" to track["artist"], "count" to 0, "track" to track,
                    "memberId" to memberIds.getOrNull(index), "playlistRevision" to revision)
            },
            "total" to total,
        )
    }

    private suspend fun page(query: EchoPhoneCatalogQuery, sort: String, descending: Boolean): Map<String, Any?> {
        val result = if (query.kind == "playlists") catalog.mobilePlaylists(query, sort, descending) else catalog.page(query)
        val rows = if (query.kind == "songs" || query.kind == "liked") {
            val ids = result.entries.map { it.id }
            if (ids.isEmpty()) emptyMap() else database.trackDao().getTracksByIds(ids).associateBy { it.id }
        } else emptyMap()
        val tracks = describe(rows.values.toList()).associateBy { it["id"] }
        val ids = result.entries.map { it.id }
        val managed = if (query.kind == "playlists" && ids.isNotEmpty()) withContext(Dispatchers.IO) {
            database.query(SimpleSQLiteQuery("SELECT id, name, source, artworkUri FROM library_playlists WHERE id IN (${ids.joinToString { "?" }})",
                ids.toTypedArray())).use { cursor -> buildMap {
                while (cursor.moveToNext()) {
                    val row = app.echo.android.model.library.EchoPlaylist(cursor.getString(0), cursor.getString(1), source = cursor.getString(2))
                    put(row.id, (row.canEdit && !row.isFilePlaylist) to playlistCoverId(row.id, cursor.getString(3)))
                }
            } }
        } else emptyMap()
        val entries = result.entries.map { entry ->
                val edit = managed[entry.id]
                mapOf("id" to entry.id, "title" to entry.title, "subtitle" to entry.subtitle,
                    "count" to entry.count, "coverId" to (edit?.second ?: entry.coverId),
                    "track" to tracks[entry.id], "editable" to (edit?.first == true && !entry.id.startsWith("local:rule:")))
        }
        return mapOf(
            "total" to result.total,
            "entries" to entries,
        )
    }

    private val playlistWrites = Mutex()

    /** Library row for a widget's quality tags; null for tracks outside the device library. */
    suspend fun widgetTrack(id: String): LibraryTrackEntity? = local.track(id)

    suspend fun isFavoriteTrack(id: String): Boolean = database.playlistDao().isFavorite(id)

    /** Same rule as the app's favorite button: only device library tracks. */
    suspend fun toggleFavoriteTrack(id: String): Boolean = playlistWrites.withLock {
        if (local.track(id) == null) false else repository.toggleFavorite(id)
    }

    private suspend fun change(call: MethodCall): Any? = playlistWrites.withLock {
        fun value(key: String) = requireNotNull(call.argument<String>(key))
        when (value("action")) {
            "toggleFavorite" -> {
                checkNotNull(local.track(value("trackId")))
                repository.toggleFavorite(value("trackId"))
            }
            "create" -> repository.createLocalPlaylist(value("name"))?.id
            "rename" -> repository.renameLocalPlaylist(value("id"), value("name"))
            "delete" -> repository.deleteLocalPlaylist(value("id"))
            "add" -> {
                checkNotNull(local.track(value("trackId")))
                repository.addTrackToLocalPlaylist(value("id"), value("trackId"))
            }
            "addMany" -> members.add(value("id"), requireNotNull(call.argument<List<String>>("trackIds")))
            "moveMember" -> members.move(value("id"), requireNotNull(call.argument<Number>("memberId")).toLong(),
                requireNotNull(call.argument<Number>("anchorId")).toLong(), requireNotNull(call.argument<Number>("revision")).toLong())
            "moveFileMember" -> filePlaylists.move(value("id"), value("trackId"), targetId = value("anchorId"))
            "remove" -> repository.removeTrackFromLocalPlaylist(value("id"), value("trackId"))
            "removeMembers" -> members.remove(value("id"), requireNotNull(call.argument<List<Number>>("memberIds")).map { it.toLong() },
                requireNotNull(call.argument<Number>("revision")).toLong())
            else -> throw IllegalArgumentException("Unknown collection action")
        }
    }

    private suspend fun homeFeed(): Map<String, List<Map<String, Any?>>> =
        homeKinds.associateWith { kind -> describe(homeTracks(kind, number = 1, limit = 10, exactTotal = false).first) }

    private suspend fun homeTracks(
        kind: String,
        number: Int,
        query: String = "",
        limit: Int = 50,
        exactTotal: Boolean = true,
    ): Pair<List<LibraryTrackEntity>, Int> = withContext(Dispatchers.IO) {
        require(number in 1..100_000)
        val (join, order) = when (kind) {
            "recent" -> """JOIN (SELECT trackId, MAX(playedAtEpochMs) AS latest
                FROM library_play_events GROUP BY trackId) h ON h.trackId = t.id""" to "h.latest DESC"
            "frequent" -> "JOIN library_playback_stats s ON s.trackId = t.id" to "s.playCount DESC"
            "added" -> "" to "t.addedAtMs DESC"
            else -> throw IllegalArgumentException("Unknown home collection")
        }
        val scope = """FROM library_tracks t $join WHERE t.source IN ('mediastore','saf')
            AND NOT EXISTS (SELECT 1 FROM library_hidden_tracks hidden WHERE hidden.trackId = t.id)
            AND (? = '' OR t.title LIKE ? ESCAPE '\' OR t.artist LIKE ? ESCAPE '\'
                OR t.album LIKE ? ESCAPE '\')"""
        val pattern = "%${escapeSqlLikeArgument(query)}%"
        val args = arrayOf<Any>(query, pattern, pattern, pattern)
        database.withTransaction {
            val total = if (!exactTotal) null else database.query(SimpleSQLiteQuery("SELECT COUNT(*) $scope", args)).use {
                if (it.moveToFirst()) it.getInt(0) else 0
            }
            val rows = database.trackDao().queryTracks(SimpleSQLiteQuery(
                "SELECT t.* $scope ORDER BY $order, t.id LIMIT ? OFFSET ?", arrayOf<Any>(*args, limit, (number - 1) * limit)
            ))
            rows to (total ?: rows.size)
        }
    }

    private companion object {
        val homeKinds = listOf("recent", "added", "frequent")
    }

    suspend fun describe(rows: List<LibraryTrackEntity>): List<Map<String, Any?>> {
        if (rows.isEmpty()) return emptyList()
        val favorites = withContext(Dispatchers.IO) {
            buildSet {
                for (chunk in rows.chunked(400)) {
                    val placeholders = chunk.joinToString(",") { "?" }
                    database.query(SimpleSQLiteQuery("SELECT trackId FROM library_favorites WHERE trackId IN ($placeholders)",
                        chunk.map { it.id }.toTypedArray())).use { cursor ->
                        while (cursor.moveToNext()) add(cursor.getString(0))
                    }
                }
            }
        }
        return rows.map { track ->
            mapOf("id" to track.id, "title" to track.title, "artist" to track.artist, "album" to track.album,
                "albumArtist" to track.albumArtist, "albumId" to track.albumKey.takeIf { it.isNotBlank() },
                "durationMs" to track.durationMs, "mimeType" to track.mimeType,
                "fileName" to track.fileName, "folder" to track.relativePath, "sampleRateHz" to track.sampleRateHz, "pinyinTitle" to track.pinyinTitle,
                "channelCount" to track.dsdChannelCount,
                "mqa" to track.mqa, "rating" to track.rating,
                "clipStartMs" to track.clipStartMs, "clipEndMs" to track.clipEndMs,
                "trackNumber" to track.trackNumber, "discNumber" to track.discNumber, "year" to track.year,
                "favorite" to (track.id in favorites), "hasArtwork" to (track.artworkUri != null))
        }
    }

    private val playlistCoverDirectory get() = File(context.filesDir, "playlist-covers")

    private fun customCover(uri: String?): File? = uri?.let(Uri::parse)?.takeIf { it.scheme == "file" }
        ?.path?.let(::File)?.takeIf { it.parentFile == playlistCoverDirectory }

    private fun playlistCoverId(id: String, uri: String?): String? =
        customCover(uri)?.let { "playlist-cover:$id:${it.name}" }

    suspend fun savePlaylistCover(id: String, jpeg: ByteArray): String? = playlistWrites.withLock { withContext(Dispatchers.IO) {
        val previous = database.playlistDao().getPlaylist(id) ?: return@withContext null
        val directory = playlistCoverDirectory
        check(directory.isDirectory || directory.mkdirs())
        val file = File.createTempFile("cover-", ".jpg", directory)
        var saved = false
        try {
            file.writeBytes(jpeg)
            val uri = Uri.fromFile(file).toString()
            saved = repository.setPlaylistArtwork(id, uri)
            if (saved) removeUnusedPlaylistCover(previous.artworkUri)
            if (saved) playlistCoverId(id, uri) else null
        } finally {
            if (!saved) file.delete()
        }
    } }

    private fun removeUnusedPlaylistCover(uri: String?) {
        val file = customCover(uri) ?: return
        val inUse = database.query(SimpleSQLiteQuery(
            "SELECT 1 FROM library_playlists WHERE artworkUri = ? LIMIT 1", arrayOf(uri),
        )).use { it.moveToFirst() }
        if (!inUse) file.delete()
    }

    private suspend fun pinnedPlaylists(): List<Map<String, Any?>> = withContext(Dispatchers.IO) {
        database.experienceDao().observeHomePins().first().mapNotNull { id ->
            database.playlistDao().getPlaylist(id)?.let { row ->
                mapOf("id" to id, "title" to row.name, "subtitle" to "", "count" to row.trackCount,
                    "coverId" to playlistCoverId(id, row.artworkUri))
            }
        }
    }

    private suspend fun artwork(id: String, size: Int): ByteArray? = withContext(artworkIo) {
        val uri = if (id.startsWith("playlist-cover:")) {
            val key = id.removePrefix("playlist-cover:")
            val playlistId = key.substringBeforeLast(':')
            customCover(database.playlistDao().getPlaylist(playlistId)?.artworkUri)
                ?.takeIf { it.name == key.substringAfterLast(':') }?.let(Uri::fromFile)
        } else local.track(id)?.artworkUri?.let(Uri::parse)
        if (uri == null) return@withContext null
        if (uri.scheme !in setOf("content", "file")) return@withContext null
        val edge = size.coerceIn(48, 768)
        val resolver = context.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@withContext null
        val options = BitmapFactory.Options().apply {
            while (maxOf(bounds.outWidth, bounds.outHeight) / inSampleSize.coerceAtLeast(1) > edge * 2) {
                inSampleSize = inSampleSize.coerceAtLeast(1) * 2
            }
        }
        val bitmap = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            ?: return@withContext null
        val scale = minOf(1f, edge.toFloat() / maxOf(bitmap.width, bitmap.height))
        val scaled = Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt().coerceAtLeast(1),
            (bitmap.height * scale).toInt().coerceAtLeast(1), true)
        try {
            ByteArrayOutputStream().use { stream ->
                if (scaled.compress(Bitmap.CompressFormat.JPEG, 88, stream)) stream.toByteArray() else null
            }
        } finally {
            if (scaled !== bitmap) scaled.recycle()
            bitmap.recycle()
        }
    }
}
