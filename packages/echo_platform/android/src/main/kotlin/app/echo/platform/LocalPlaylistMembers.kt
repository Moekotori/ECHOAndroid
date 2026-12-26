package app.echo.platform

import android.database.sqlite.SQLiteException
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibraryPlaylistEntity
import app.echo.android.data.LibraryFavoriteEntity
import app.echo.android.data.LibraryPlaylistTrackEntity
import app.echo.android.data.createOrderedLocalPlaylist
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.addTracksToPlaylist
import app.echo.android.data.escapeSqlLikeArgument
import app.echo.android.data.playlistMemberBrowseQuery
import app.echo.android.model.library.EchoPlaylist
import app.echo.android.model.library.PlaylistImportLimits
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Membership writes for user-managed Room playlists. Each write touches only the
 * rows it changes, so dragging or bulk edits stay fast in long playlists.
 */
internal class LocalPlaylistMembers(
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val coverId: (String, String?) -> String? = { _, _ -> null },
) {
    data class Page(val rows: List<Pair<Long, LibraryTrackEntity>>, val total: Int, val revision: Long)

    suspend fun page(id: String, query: String, browse: LocalBrowseOptions?, page: Int, limit: Int = 50): Page? =
        withContext(Dispatchers.IO) {
            database.withTransaction {
                val playlist = database.playlistDao().getPlaylist(id)
                if (playlist == null || !editable(playlist)) return@withTransaction null
                val offset = (page - 1) * limit
                val content = if (browse == null) {
                    readPage(offset, limit) { size -> manualQuery(id, query, size, offset) }
                } else {
                    fun sorted(useFts: Boolean) = readPage(offset, limit) { size ->
                        playlistMemberBrowseQuery(id, query, browse.sort, browse.filter, size, if (size == null) 0 else offset, useFts)
                    }
                    try {
                        sorted(true)
                    } catch (error: SQLiteException) {
                        if (query.isBlank()) throw error
                        sorted(false)
                    }
                }
                val (references, total) = content
                val tracks = references.map { it.second }.distinct().chunked(CHUNK)
                    .flatMap { database.trackDao().getTracksByIds(it) }.associateBy { it.id }
                Page(references.map { (rowId, trackId) -> rowId to tracks.getValue(trackId) }, total, playlist.updatedAtEpochMs)
            }
        }

    private fun readPage(offset: Int, limit: Int, query: (Int?) -> SimpleSQLiteQuery): Pair<List<Pair<Long, String>>, Int> {
        val rows = database.query(query(limit)).use { cursor ->
            buildList { while (cursor.moveToNext()) add(cursor.getLong(0) to cursor.getString(1)) }
        }
        val total = if (rows.size < limit && (offset == 0 || rows.isNotEmpty())) offset + rows.size
            else database.query(query(null)).use { it.moveToFirst(); it.getInt(0) }
        return rows to total
    }

    private fun manualQuery(id: String, query: String, limit: Int?, offset: Int): SimpleSQLiteQuery {
        val selection = if (limit == null) "COUNT(*)" else "member.rowid, t.id"
        val pattern = "%${escapeSqlLikeArgument(query)}%"
        val scope = """FROM library_playlist_tracks member JOIN visible_library_tracks t ON t.id = member.trackId
            WHERE member.playlistId = ? AND t.source IN ('mediastore', 'saf')
            AND (t.contentUri LIKE 'content:%' OR t.contentUri LIKE 'file:%')
            AND (? = '' OR t.title LIKE ? ESCAPE '\' OR
                (COALESCE(t.artist, '') || ' · ' || COALESCE(t.album, '')) LIKE ? ESCAPE '\')"""
        return if (limit == null) SimpleSQLiteQuery("SELECT $selection $scope", arrayOf(id, query, pattern, pattern))
        else SimpleSQLiteQuery("SELECT $selection $scope ORDER BY member.position, t.title COLLATE NOCASE, t.id, member.rowid LIMIT ? OFFSET ?",
            arrayOf<Any>(id, query, pattern, pattern, limit, offset))
    }

    /** Row IDs survive position updates. The playlist revision guards against reused IDs after replacement. */
    suspend fun move(id: String, member: Long, anchor: Long, expectedRevision: Long): Long? = withContext(Dispatchers.IO) {
        if (member == anchor) return@withContext null
        database.withTransaction {
            val dao = database.playlistDao()
            val playlist = dao.getPlaylist(id)
            if (!editable(playlist) || playlist?.updatedAtEpochMs != expectedRevision) return@withTransaction null
            val from = position(id, member) ?: return@withTransaction null
            val to = position(id, anchor) ?: return@withTransaction null
            if (from == to) return@withTransaction null
            val lower = minOf(from, to)
            val upper = maxOf(from, to)
            val db = database.openHelper.writableDatabase
            // Park the interval so shifting adjacent duplicates cannot collide with their primary keys.
            db.execSQL("UPDATE library_playlist_tracks SET position = -position - 1 WHERE playlistId = ? AND position BETWEEN ? AND ?",
                arrayOf<Any>(id, lower, upper))
            db.execSQL("""UPDATE library_playlist_tracks
                SET position = CASE WHEN rowid = ? THEN ? ELSE -position - 1 + ? END
                WHERE playlistId = ? AND position BETWEEN ? AND ?""",
                arrayOf<Any>(member, to, if (from < to) -1 else 1, id, -upper - 1, -lower - 1))
            val revision = nextRevision(expectedRevision)
            dao.refreshMembershipSummary(id, revision)
            revision
        }
    }

    private fun position(id: String, member: Long): Int? = database.query(SimpleSQLiteQuery(
        "SELECT position FROM library_playlist_tracks WHERE playlistId = ? AND rowid = ?", arrayOf<Any>(id, member),
    )).use { if (it.moveToFirst()) it.getInt(0) else null }

    private fun nextRevision(previous: Long) = maxOf(System.currentTimeMillis(), previous + 1)

    /** A playback queue may also contain remote, plugin and transient file handles. */
    suspend fun eligible(trackIds: List<String>): List<String> = withContext(Dispatchers.IO) {
        eligibleEntries(trackIds)
    }

    private fun eligibleEntries(trackIds: List<String>): List<String> {
        require(trackIds.size <= PlaylistImportLimits.MaxEntries)
        val local = localIds(trackIds.distinct())
        return trackIds.filter(local::contains)
    }

    /** Recheck eligibility in the same transaction as creation. Queue positions may repeat. */
    suspend fun saveQueue(id: String?, name: String?, trackIds: List<String>) = withContext(Dispatchers.IO) {
        database.withTransaction {
            val entries = eligibleEntries(trackIds)
            if (entries.isNotEmpty()) {
                if (id == null) {
                    checkNotNull(repository.createOrderedLocalPlaylist(requireNotNull(name), entries, preserveOccurrences = true))
                } else {
                    val dao = database.playlistDao()
                    val playlist = checkNotNull(dao.getPlaylist(id))
                    require(editable(playlist))
                    if (playlist.trackCount + entries.size > PlaylistImportLimits.MaxEntries)
                        throw LibraryFailure("playlistTooLarge", "Playlist capacity exceeded")
                    val start = dao.lastPosition(id) + 1
                    entries.mapIndexed { index, trackId -> LibraryPlaylistTrackEntity(id, trackId, start + index) }
                        .chunked(CHUNK).forEach { dao.insertPlaylistTracks(it) }
                    dao.refreshMembershipSummary(id, nextRevision(playlist.updatedAtEpochMs))
                }
            }
            mapOf("added" to entries.size, "skipped" to trackIds.size - entries.size)
        }
    }

    private fun localIds(ids: List<String>): Set<String> = ids.chunked(CHUNK).flatMap { chunk ->
        database.query(SimpleSQLiteQuery(
            "SELECT id FROM library_tracks WHERE source IN ('mediastore','saf') AND id IN (${chunk.joinToString { "?" }})",
            chunk.toTypedArray(),
        )).use { cursor -> buildList { while (cursor.moveToNext()) add(cursor.getString(0)) } }
    }.toSet()

    /** Windows sent to Flutter contain only stable member keys, even for a 10,000-song selection. */
    suspend fun selection(id: String, query: String, browse: LocalBrowseOptions?): Map<String, Any> =
        withContext(Dispatchers.IO) {
            database.withTransaction {
                val list = checkNotNull(database.playlistDao().getPlaylist(id))
                require(editable(list))
                fun references(fts: Boolean) = readPage(0, PlaylistImportLimits.MaxEntries + 1) { size ->
                    if (browse == null) manualQuery(id, query, size, 0)
                    else playlistMemberBrowseQuery(id, query, browse.sort, browse.filter, size, 0, fts)
                }
                val (rows, total) = try { references(true) } catch (error: SQLiteException) {
                    if (query.isBlank() || browse == null) throw error
                    references(false)
                }
                require(total <= PlaylistImportLimits.MaxEntries)
                mapOf("revision" to list.updatedAtEpochMs, "memberIds" to rows.map { it.first },
                    "trackIds" to rows.map { it.second })
            }
        }

    suspend fun create(name: String, trackIds: List<String>) = withContext(Dispatchers.IO) {
        database.withTransaction {
            val requested = trackIds.distinct()
            val entries = eligibleEntries(requested)
            if (entries.isNotEmpty()) checkNotNull(repository.createOrderedLocalPlaylist(name, entries))
            mapOf("added" to entries.size, "present" to 0, "skipped" to requested.size - entries.size)
        }
    }

    /** Transfer actual occurrences. Do not lose repeated songs or remove the source after a partial add. */
    suspend fun transfer(id: String, memberIds: List<Long>, revision: Long, target: String?, name: String?) =
        withContext(Dispatchers.IO) {
            database.withTransaction {
                require(id != target && memberIds.size in 1..PlaylistImportLimits.MaxEntries)
                val dao = database.playlistDao()
                val source = checkNotNull(dao.getPlaylist(id))
                if (!editable(source) || source.updatedAtEpochMs != revision)
                    throw LibraryFailure("playlistChanged", "Source playlist changed")
                val rows = memberIds.distinct().chunked(CHUNK).flatMap { chunk ->
                    database.query(SimpleSQLiteQuery(
                        "SELECT rowid, trackId FROM library_playlist_tracks WHERE playlistId=? AND rowid IN (${chunk.joinToString { "?" }})",
                        arrayOf<Any>(id, *chunk.toTypedArray()),
                    )).use { c -> buildList { while (c.moveToNext()) add(c.getLong(0) to c.getString(1)) } }
                }.toMap()
                val ids = memberIds.map { rows.getValue(it) }
                require(rows.size == memberIds.size)
                val result = saveQueue(target, name, ids)
                check(result.getValue("added") == memberIds.size)
                check(remove(id, memberIds, revision) == memberIds.size)
                memberIds.size
            }
        }

    /** The favorites destination is set-like. A concurrent favorite must never be toggled off. */
    suspend fun addFavorites(trackIds: List<String>) = withContext(Dispatchers.IO) {
        database.withTransaction {
            val dao = database.playlistDao()
            val ids = trackIds.distinct()
            val entries = eligibleEntries(ids)
            val old = dao.getFavoriteTrackIds().toHashSet()
            val added = entries.filterNot(old::contains)
            val now = System.currentTimeMillis()
            added.mapIndexed { i, key -> LibraryFavoriteEntity(key, now - i) }
                .chunked(CHUNK).forEach { dao.upsertFavorites(it) }
            mapOf("added" to added.size, "present" to (entries.size - added.size), "skipped" to (ids.size - entries.size))
        }
    }

    /** Appends device tracks in the given order and skips ones already present. */
    suspend fun add(id: String, trackIds: List<String>): Map<String, Int> = withContext(Dispatchers.IO) {
        val ids = trackIds.map(String::trim).filter(String::isNotEmpty).distinct()
        require(ids.size <= PlaylistImportLimits.MaxEntries) { "Too many tracks" }
        database.withTransaction {
            val playlist = database.playlistDao().getPlaylist(id)
            if (playlist == null || !editable(playlist)) throw LibraryFailure("playlistChanged", "Playlist is read-only")
            val local = localIds(ids)
            if (playlist.trackCount + local.size > PlaylistImportLimits.MaxEntries &&
                playlist.trackCount + local.size - contained(id, local.toList()).size > PlaylistImportLimits.MaxEntries) {
                throw LibraryFailure("playlistTooLarge", "Playlist capacity exceeded")
            }
            val added = repository.addTracksToPlaylist(id, ids.filter { it in local })
            mapOf("added" to added, "present" to (local.size - added), "skipped" to (ids.size - local.size))
        }
    }

    suspend fun remove(id: String, memberIds: List<Long>, expectedRevision: Long): Int = withContext(Dispatchers.IO) {
        val ids = memberIds.distinct()
        require(ids.size <= PlaylistImportLimits.MaxEntries) { "Too many tracks" }
        database.withTransaction {
            val dao = database.playlistDao()
            val playlist = dao.getPlaylist(id)
            if (!editable(playlist) || playlist?.updatedAtEpochMs != expectedRevision) return@withTransaction 0
            val removed = ids.chunked(CHUNK).sumOf { chunk ->
                val placeholders = chunk.joinToString { "?" }
                database.openHelper.writableDatabase.compileStatement(
                    "DELETE FROM library_playlist_tracks WHERE playlistId = ? AND rowid IN ($placeholders)",
                ).use { statement ->
                    statement.bindString(1, id)
                    chunk.forEachIndexed { index, memberId -> statement.bindLong(index + 2, memberId) }
                    statement.executeUpdateDelete()
                }
            }
            check(removed == ids.size) { "Playlist entries changed" }
            if (removed > 0) dao.refreshMembershipSummary(id, nextRevision(expectedRevision))
            removed
        }
    }

    /** The subset of [trackIds] already in playlist [id]. */
    suspend fun contained(id: String, trackIds: List<String>): List<String> = withContext(Dispatchers.IO) {
        val ids = trackIds.distinct()
        require(ids.size <= PlaylistImportLimits.MaxEntries) { "Too many tracks" }
        ids.chunked(CHUNK).flatMap { database.playlistDao().existingMembers(id, it) }.distinct()
    }

    /**
     * Playlists that can receive tracks, most recently changed first. `contains` counts how
     * many of [trackIds] each one already holds; it is omitted when the selection is too large
     * to check in one query.
     */
    suspend fun targets(trackIds: List<String>, query: String = "", offset: Int = 0, exclude: String? = null): List<Map<String, Any?>> = withContext(Dispatchers.IO) {
        require(offset >= 0)
        val search = "%${escapeSqlLikeArgument(query.trim().take(256))}%"
        val ids = trackIds.distinct().takeIf { it.size <= CHUNK }.orEmpty()
        val contains = if (ids.isEmpty()) "NULL" else
            "(SELECT COUNT(DISTINCT m.trackId) FROM library_playlist_tracks m WHERE m.playlistId = p.id AND m.trackId IN (${ids.joinToString { "?" }}))"
        database.query(SimpleSQLiteQuery(
            """SELECT p.id, p.name, p.source,
                (SELECT COUNT(*) FROM library_playlist_tracks m JOIN visible_library_tracks t ON t.id=m.trackId WHERE m.playlistId=p.id), $contains,
                (SELECT m.trackId FROM library_playlist_tracks m JOIN visible_library_tracks t ON t.id = m.trackId
                    WHERE m.playlistId = p.id AND t.artworkUri IS NOT NULL ORDER BY m.position LIMIT 1)
               ,p.artworkUri,p.updatedAtEpochMs
               FROM library_playlists p WHERE p.source = 'mediastore'
               AND p.id NOT LIKE 'local:rule:%' AND p.id NOT IN ('local:liked','local:recent','local:frequent','local:never','local:added')
               AND p.id != ? AND p.name LIKE ? ESCAPE '\'
               ORDER BY p.updatedAtEpochMs DESC, p.name COLLATE NOCASE, p.id LIMIT 51 OFFSET ?""",
            arrayOf<Any>(*ids.toTypedArray(), exclude.orEmpty(), search, offset),
        )).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val row = EchoPlaylist(cursor.getString(0), cursor.getString(1), source = cursor.getString(2))
                    if (!editable(row)) continue
                    add(mapOf(
                        "id" to row.id, "title" to row.name, "count" to cursor.getInt(3),
                        "contains" to if (cursor.isNull(4)) null else cursor.getInt(4),
                        "coverId" to (coverId(row.id, cursor.getString(6)) ?: cursor.getString(5)),
                        "revision" to cursor.getLong(7),
                    ))
                }
            }
        }
    }

    private fun editable(row: LibraryPlaylistEntity?) =
        row != null && editable(EchoPlaylist(row.id, row.name, source = row.source))

    private fun editable(row: EchoPlaylist) =
        row.canEdit && !row.isFilePlaylist && !row.id.startsWith(EchoSmartRulePrefix)

    private companion object {
        const val CHUNK = 400
        const val EchoSmartRulePrefix = "local:rule:"
    }
}
