package app.echo.platform

import android.content.Context
import android.graphics.Bitmap
import app.echo.android.playback.EchoPlaybackArtwork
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
import app.echo.android.data.createOrderedLocalPlaylist
import app.echo.android.data.smartPlaylistQuery
import app.echo.android.data.FilePlaylistStore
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
    private val bands = LocalBandCatalog(database)
    private val local = EchoSharedLocalLibrary(database)
    private val history = ListeningHistoryRepository(database)
    private val listening = LocalListeningReport(database)
    val events = LocalHistoryEvents(database, history)
    private val recorder = LocalListeningRecorder(local, history, repository, MobileCloudLibrary.get(context))
    private val members = LocalPlaylistMembers(database, repository, ::playlistCoverId)
    private val layout = PlaylistLayout(database, repository, ::playlistCoverId)
    private val recovery = PlaylistHistory(database)
    private val subscriptions = PlaylistSubscriptions(database,repository,recovery)

    val homeChanges = database.invalidationTracker.createFlow("library_tracks", "library_hidden_tracks", "library_play_events", "library_playback_stats", "library_favorites", "library_smart_rules", "library_playlists", "mobile_playlist_layout")
    private val artworkIo = Dispatchers.IO.limitedParallelism(2)
    private val localArtwork = LocalArtwork(context)
    private val artworkCache = object : android.util.LruCache<String, ByteArray>(12 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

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
            val bandNames = call.argument<List<String>>("bandNames")
            val bandConflicts = call.argument<List<String>>("bandConflicts").orEmpty()
            val browse = call.argument<Map<String, Any?>>("collectionBrowse")?.let(::localBrowseOptions)
            val playlist = if (kind == "songs" && parent == "playlist" && parentId != null) {
                members.page(parentId, query, browse, number)
            } else null
            when {
                kind == "bands" && call.hasArgument("afterArtist") ->
                    bands.candidates(requireNotNull(call.argument<String>("afterArtist")))
                kind == "bands" -> bands.groups(requireNotNull(call.argument("bandGroups")), bandConflicts)
                kind == "songs" && parent == "artist" && bandNames != null ->
                    trackPage(bands.tracks(bandNames, number, bandConflicts))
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
                    call.argument<String>("groupSort") ?: "name", call.argument<Boolean>("descending") == true,
                    call.argument<String>("playlistScope").orEmpty(), call.argument("playlistFolder"))
            }
        }
        "homeFeed" -> homeFeed()
        "pinnedPlaylists" -> layout.pinned()
        "playlistFolders" -> layout.folders()
        "playlistHistory" -> recovery.list()
        "playlistSubscriptions" -> if (call.argument<String>("action") in setOf("list", "match")) {
            subscriptions.call(call.arguments as Map<*, *>)
        } else playlistWrites.withLock { subscriptions.call(call.arguments as Map<*, *>) }
        "trackPlaylists" -> layout.containing(requireNotNull(call.argument("trackId")))
        "playlistSelection" -> members.selection(requireNotNull(call.argument("id")), call.argument<String>("query").orEmpty(),
            call.argument<Map<String, Any?>>("browse")?.let(::localBrowseOptions))
        "monthlyListeningRecap" -> listening.monthlyRecap(requireNotNull(call.argument<Int>("monthsAgo")))
        "listeningEvents", "deleteListeningEvent", "pruneListeningEvents", "clearListeningEvents" -> events.call(call)
        "listeningEventTrack" -> local.publishedTrack(requireNotNull(call.argument<String>("id")))?.let { describe(listOf(it)).single() }
        "listeningReport" -> listening.report(requireNotNull(call.argument<String>("range")))
        "listeningRanking" -> listening.ranking(
            requireNotNull(call.argument<String>("range")),
            requireNotNull(call.argument<String>("kind")),
            call.argument<String>("order") ?: "plays",
            call.argument<Int>("limit") ?: 10,
        )
        "isFavorite" -> database.playlistDao().isFavorite(requireNotNull(call.argument<String>("trackId")))
        "playlistQueueTracks" -> members.eligible(requireNotNull(call.argument<List<String>>("trackIds")))
        "playlistTargets" -> members.targets(call.argument<List<String>>("trackIds").orEmpty(),
            call.argument<String>("query").orEmpty(), call.argument<Int>("offset") ?: 0, call.argument("exclude"))
        "playlistContains" -> members.contained(
            requireNotNull(call.argument<String>("id")), call.argument<List<String>>("trackIds").orEmpty(),
        )
        "collectionChange" -> change(call)
        "artwork" -> artwork(requireNotNull(call.argument<String>("id")), call.argument<Int>("size") ?: 192)
        else -> error("Unknown library request")
    }

    @Suppress("UNCHECKED_CAST")
    suspend fun playlistSongs(id: String, query: String, options: Map<String, Any?>?): List<PlaylistSong> =
        withContext(Dispatchers.IO) {
            database.withTransaction {
                val browse = options?.let(::localBrowseOptions)
                val row = database.playlistDao().getPlaylist(id)
                val editable = row != null && app.echo.android.model.library.EchoPlaylist(id, row.name, source = row.source).canEdit
                if (editable && !FilePlaylistStore.owns(id)) {
                    val snapshot = members.selection(id, query, browse)
                    val ids = snapshot.getValue("trackIds") as List<String>
                    val keys = snapshot.getValue("memberIds") as List<Long>
                    return@withTransaction ids.mapIndexed { i, track -> PlaylistSong(track, keys[i]) }
                }
                val tracks = when {
                    id == "local:liked" && browse == null -> database.playlistDao().listFavoriteTracksForBrowse(10_001, 0)
                    id == "local:liked" && browse != null -> catalog.browsedTracks("liked", 1, query, null, null, browse.sort, browse.filter, 10_001).first
                    else -> playlistExportOrder(id, query, options, true).orEmpty()
                }
                tracks.map { PlaylistSong(it.id, null) }
            }
        }

    suspend fun playlistExportOrder(id: String, query: String, options: Map<String, Any?>?, inPage: Boolean): List<LibraryTrackEntity>? {
        val browse = options?.let(::localBrowseOptions)
        val limit = 10_001
        if (app.echo.android.data.FilePlaylistStore.owns(id)) return filePage(id, 1, query, browse, limit).first
        if (browse == null && id.startsWith("local:rule:")) return database.trackDao().queryTracks(smartPlaylistQuery(id, limit))
        if (browse == null) return if (inPage) database.playlistDao().listPlaylistTracksForBrowse(id, limit, 0) else null
        members.page(id, query, browse, 1, limit)?.let { return it.rows.map { row -> row.second } }
        return database.withTransaction {
            val sorted = catalog.browsedTracks("songs", 1, query, "playlist", id, browse.sort, browse.filter, limit).first
            // Smart rules define the membership. They have no stored occurrences to expand.
            if (id.startsWith("local:rule:")) return@withTransaction sorted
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
            if (browse == null && query.isBlank() && pageSize == 50) {
                filePlaylists.manualWindow(id, (page - 1) * pageSize, pageSize)?.let { return@withContext it }
            }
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

    private suspend fun page(query: EchoPhoneCatalogQuery, sort: String, descending: Boolean, scope: String, folder: String?): Map<String, Any?> {
        val result = if (query.kind == "playlists") catalog.mobilePlaylists(query, sort, descending, scope, folder) else catalog.page(query)
        val rows = if (query.kind == "songs" || query.kind == "liked") {
            val ids = result.entries.map { it.id }
            if (ids.isEmpty()) emptyMap() else database.trackDao().getTracksByIds(ids).associateBy { it.id }
        } else emptyMap()
        val tracks = describe(rows.values.toList()).associateBy { it["id"] }
        val ids = result.entries.map { it.id }
        val managed = if (query.kind == "playlists") layout.describe(ids) else emptyMap()
        val entries = result.entries.map { entry ->
                val edit = managed[entry.id]
                mapOf("id" to entry.id, "title" to entry.title, "subtitle" to entry.subtitle,
                    "count" to entry.count, "coverId" to (edit?.get("coverId") ?: entry.coverId),
                    "folder" to edit?.get("folder"), "pinned" to edit?.get("pinned"),
                    "track" to tracks[entry.id], "editable" to (edit?.get("editable") == true))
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
            "delete" -> recovery.protect(value("id"), "delete") { repository.deleteLocalPlaylist(value("id")) }
            "createWithTracks" -> members.create(value("name"), requireNotNull(call.argument<List<String>>("trackIds")))
            "layout" -> layout.set(value("id"), call.argument("folder"), call.argument("pinned"))
            "restorePlaylist" -> recovery.restore(requireNotNull(call.argument<Number>("event")).toLong(), call.argument("name"))
            "forgetPlaylist" -> recovery.discard(requireNotNull(call.argument<Number>("event")).toLong())
            "copyView" -> database.withTransaction {
                val id = value("id")
                val rows = requireNotNull(playlistExportOrder(id, call.argument<String>("query").orEmpty(), call.argument("browse"), true))
                require(rows.isNotEmpty() && rows.size <= 10_000)
                if (FilePlaylistStore.owns(id)) filePlaylists.createFromTracks(value("name"), rows).id
                else repository.createOrderedLocalPlaylist(value("name"), rows.map { it.id }, preserveOccurrences = true)?.id
            }
            "transfer" -> recovery.protect(value("id"), "move") {
                members.transfer(value("id"), requireNotNull(call.argument<List<Number>>("memberIds")).map { it.toLong() },
                    requireNotNull(call.argument<Number>("revision")).toLong(), call.argument("target"), call.argument("name"))
            }
            "add" -> {
                checkNotNull(local.track(value("trackId")))
                repository.addTrackToLocalPlaylist(value("id"), value("trackId"))
            }
            "saveQueue" -> members.saveQueue(call.argument("id"), call.argument("name"),
                requireNotNull(call.argument<List<String>>("trackIds")))
            "addFavorites" -> members.addFavorites(requireNotNull(call.argument<List<String>>("trackIds")))
            "addMany" -> members.add(value("id"), requireNotNull(call.argument<List<String>>("trackIds")))
            "moveMember" -> members.move(value("id"), requireNotNull(call.argument<Number>("memberId")).toLong(),
                requireNotNull(call.argument<Number>("anchorId")).toLong(), requireNotNull(call.argument<Number>("revision")).toLong())
            "moveFileMember" -> filePlaylists.move(value("id"), value("trackId"), targetId = value("anchorId"))
            "remove" -> recovery.protect(value("id"), "remove") {
                repository.removeTrackFromLocalPlaylist(value("id"), value("trackId"))
            }
            "removeMembers" -> recovery.protect(value("id"), "remove") {
                members.remove(value("id"), requireNotNull(call.argument<List<Number>>("memberIds")).map { it.toLong() },
                    requireNotNull(call.argument<Number>("revision")).toLong())
            }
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
            // The home shelf only needs ten distinct visible songs. Read a prefix via
            // the time index. Break ties exactly like the full query, even at row 128.
            // Repeats, missing files or hidden tracks can exhaust the prefix.
            if (kind == "recent" && !exactTotal && number == 1 && query.isEmpty()) {
                val recent = database.trackDao().queryTracks(SimpleSQLiteQuery(
                    """SELECT t.* FROM (
                        SELECT trackId, MAX(playedAtEpochMs) AS latest FROM (
                            SELECT trackId, playedAtEpochMs FROM library_play_events
                            ORDER BY playedAtEpochMs DESC, trackId LIMIT 128
                        ) GROUP BY trackId
                    ) h JOIN library_tracks t ON h.trackId = t.id
                    WHERE t.source IN ('mediastore','saf')
                    AND NOT EXISTS (SELECT 1 FROM library_hidden_tracks hidden WHERE hidden.trackId = t.id)
                    ORDER BY h.latest DESC, t.id LIMIT ?""", arrayOf(limit),
                ))
                if (recent.size == limit) return@withTransaction recent to recent.size
            }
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
                "fileName" to track.fileName, "folder" to track.relativePath, "sizeBytes" to track.sizeBytes,
                "sampleRateHz" to track.sampleRateHz, "pinyinTitle" to track.pinyinTitle,
                "channelCount" to track.dsdChannelCount,
                "mqa" to track.mqa, "rating" to track.rating,
                "clipStartMs" to track.clipStartMs, "clipEndMs" to track.clipEndMs,
                "trackNumber" to track.trackNumber, "discNumber" to track.discNumber, "year" to track.year,
                "favorite" to (track.id in favorites), "hasArtwork" to (track.artworkUri != null || localArtworkTrack(track.id)))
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
            "SELECT 1 FROM library_playlists WHERE artworkUri = ? UNION ALL SELECT 1 FROM mobile_playlist_history WHERE artwork = ? LIMIT 1", arrayOf(uri, uri),
        )).use { it.moveToFirst() }
        if (!inUse) file.delete()
    }

    private suspend fun artwork(id: String, size: Int): ByteArray? = withContext(artworkIo) {
        val edge = size.coerceIn(48, 768)
        val cacheKey = "$id@$edge"
        artworkCache.get(cacheKey)?.let { return@withContext it }
        val bitmap = if (id.startsWith("playlist-cover:")) {
            val key = id.removePrefix("playlist-cover:")
            val playlistId = key.substringBeforeLast(':')
            val uri = customCover(database.playlistDao().getPlaylist(playlistId)?.artworkUri)
                ?.takeIf { it.name == key.substringAfterLast(':') }?.let(Uri::fromFile)
            EchoPlaybackArtwork.load(context, uri?.toString(), null, edge * 2)
        } else local.track(id)?.let { localArtwork.load(it, edge * 2) }
        if (bitmap == null) return@withContext null
        val scale = minOf(1f, edge.toFloat() / maxOf(bitmap.width, bitmap.height))
        val scaled = Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt().coerceAtLeast(1),
            (bitmap.height * scale).toInt().coerceAtLeast(1), true)
        try {
            ByteArrayOutputStream().use { stream ->
                if (scaled.compress(Bitmap.CompressFormat.JPEG, 88, stream)) {
                    stream.toByteArray().also { bytes ->
                        if (bytes.size <= 1024 * 1024) artworkCache.put(cacheKey, bytes)
                    }
                } else null
            }
        } finally {
            if (scaled !== bitmap) scaled.recycle()
            bitmap.recycle()
        }
    }
}
