package app.echo.platform

import android.database.sqlite.SQLiteException
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibraryPlaylistEntity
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
        val scope = """FROM library_playlist_tracks member JOIN library_tracks t ON t.id = member.trackId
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
                    require(editable(playlist) && playlist.trackCount + entries.size <= PlaylistImportLimits.MaxEntries)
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

    /** Appends device tracks in the given order and skips ones already present. */
    suspend fun add(id: String, trackIds: List<String>): Map<String, Int> = withContext(Dispatchers.IO) {
        val ids = trackIds.map(String::trim).filter(String::isNotEmpty).distinct()
        require(ids.size <= PlaylistImportLimits.MaxEntries) { "Too many tracks" }
        if (!editable(database.playlistDao().getPlaylist(id))) throw IllegalStateException("Playlist is read-only")
        val local = localIds(ids)
        val added = repository.addTracksToPlaylist(id, ids.filter { it in local })
        mapOf("added" to added, "present" to (local.size - added), "skipped" to (ids.size - local.size))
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
    suspend fun targets(trackIds: List<String>): List<Map<String, Any?>> = withContext(Dispatchers.IO) {
        val ids = trackIds.distinct().takeIf { it.size <= CHUNK }.orEmpty()
        val contains = if (ids.isEmpty()) "NULL" else
            "(SELECT COUNT(DISTINCT m.trackId) FROM library_playlist_tracks m WHERE m.playlistId = p.id AND m.trackId IN (${ids.joinToString { "?" }}))"
        database.query(SimpleSQLiteQuery(
            """SELECT p.id, p.name, p.source, p.trackCount, $contains,
                (SELECT m.trackId FROM library_playlist_tracks m JOIN library_tracks t ON t.id = m.trackId
                    WHERE m.playlistId = p.id AND t.artworkUri IS NOT NULL ORDER BY m.position LIMIT 1)
               FROM library_playlists p WHERE p.source = 'mediastore'
               ORDER BY p.updatedAtEpochMs DESC, p.name COLLATE NOCASE, p.id LIMIT $TARGET_LIMIT""",
            ids.toTypedArray(),
        )).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val row = EchoPlaylist(cursor.getString(0), cursor.getString(1), source = cursor.getString(2))
                    if (!editable(row)) continue
                    add(mapOf(
                        "id" to row.id, "title" to row.name, "count" to cursor.getInt(3),
                        "contains" to if (cursor.isNull(4)) null else cursor.getInt(4),
                        "coverId" to cursor.getString(5),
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
        const val TARGET_LIMIT = 1_000
        const val EchoSmartRulePrefix = "local:rule:"
    }
}
