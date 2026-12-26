package app.echo.platform

import android.os.CancellationSignal
import app.echo.android.data.localTrackFilterPredicate
import app.echo.android.model.library.LibraryTrackFilter
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import kotlinx.coroutines.flow.first
import app.echo.android.data.LibraryAlbumDiscOrder
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.escapeSqlLikeArgument
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext

/**
 * Local albums read from Room's album summaries, which the scanner rebuilds from visible tracks.
 * Each album carries one representative track, preferring one with artwork, for its cover and format.
 */
internal class LocalAlbumCatalog(
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val describe: suspend (List<LibraryTrackEntity>) -> List<Map<String, Any?>>,
) {
    suspend fun albums(query: String, albumArtist: String?, offset: Int, limit: Int,
        sort: String, descending: Boolean, filter: LibraryTrackFilter?, exactTotal: Boolean = true): Map<String, Any?> {
        val (rows, total) = withContext(Dispatchers.IO) {
            fun read(signal: CancellationSignal? = null): Pair<List<AlbumRow>, Long> {
                val (predicate, filterArgs) = filter?.copy(favoritesOnly = false)?.let(::localTrackFilterPredicate) ?: ("" to emptyList())
                val args = mutableListOf<Any>()
                val scope = buildString {
                    append("FROM library_album_summaries s WHERE s.isRemote = 0")
                    if (filter?.favoritesOnly == true) {
                        append(" AND s.albumKey IN (SELECT albumKey FROM library_liked_albums)")
                    }
                    for (term in browseTerms(query)) {
                        val needle = "%${escapeSqlLikeArgument(term)}%"
                        append(""" AND (s.title LIKE ? ESCAPE '\' OR s.albumArtist LIKE ? ESCAPE '\'
                            OR s.artist LIKE ? ESCAPE '\' OR s.pinyinTitle LIKE lower(?) ESCAPE '\'
                            OR s.pinyinArtist LIKE lower(?) ESCAPE '\')""")
                        repeat(5) { args.add(needle) }
                    }
                    if (!albumArtist.isNullOrEmpty()) {
                        append(" AND s.albumArtist = ?")
                        args.add(albumArtist)
                    }
                    if (predicate.isNotEmpty()) {
                        append(""" AND s.albumKey IN (SELECT albumKey FROM visible_library_tracks AS library_tracks
                            WHERE source IN ('mediastore','saf') $predicate)""")
                        args.addAll(filterArgs)
                    }
                }
                val order = when (sort) {
                    "album" -> "s.title COLLATE NOCASE"
                    "artist" -> "COALESCE(s.albumArtist,s.artist) COLLATE NOCASE"
                    "duration" -> "s.durationMs"
                    "count" -> "s.trackCount"
                    "year" -> "(s.year IS NULL OR s.year <= 0), s.year"
                    "releaseDate" -> "(releaseDate IS NULL), releaseDate"
                    else -> throw IllegalArgumentException("Unknown album order")
                } + (if (descending) " DESC" else " ASC")
                val releaseDateColumn = if (sort == "releaseDate") {
                    """, COALESCE(
                        (SELECT MIN(t.releaseDate) FROM visible_library_tracks t
                            WHERE t.albumKey = s.albumKey AND $local),
                        CASE WHEN s.year > 0 THEN printf('%04d', s.year) END
                    ) AS releaseDate"""
                } else ""
                val rows = database.query(SimpleSQLiteQuery(
                    """SELECT s.albumKey, s.title, s.albumArtist, s.artist, s.year, s.trackCount, s.durationMs,
                        (SELECT t.id FROM visible_library_tracks t
                            WHERE t.albumKey = s.albumKey AND $local
                            ORDER BY t.artworkUri IS NULL, $trackOrder LIMIT 1) AS leadId
                    FROM (
                        SELECT s.albumKey, s.title, s.albumArtist, s.artist, s.year, s.trackCount, s.durationMs
                            $releaseDateColumn
                        $scope ORDER BY $order, s.albumKey LIMIT ? OFFSET ?
                    ) s ORDER BY $order, s.albumKey""",
                    (args + (if (exactTotal) limit else limit + 1) + offset).toTypedArray(),
                ), signal).use { cursor ->
                    buildList {
                        while (cursor.moveToNext()) {
                            add(AlbumRow(
                                id = cursor.getString(0),
                                title = cursor.getString(1),
                                albumArtist = cursor.getString(2) ?: cursor.getString(3).orEmpty(),
                                year = if (cursor.isNull(4)) null else cursor.getInt(4),
                                trackCount = cursor.getInt(5),
                                durationMs = cursor.getLong(6),
                                leadId = cursor.getString(7),
                            ))
                        }
                    }
                }
                val total = if (!exactTotal || (rows.size < limit && (offset == 0 || rows.isNotEmpty()))) {
                    offset.toLong() + rows.size
                } else database.query(SimpleSQLiteQuery("SELECT COUNT(*) $scope", args.toTypedArray())).use {
                    if (it.moveToFirst()) it.getLong(0) else 0L
                }
                return (if (exactTotal) rows else rows.take(limit)) to total
            }
            if (exactTotal) database.withTransaction { read() } else suspendCancellableCoroutine { continuation ->
                val signal = CancellationSignal()
                continuation.invokeOnCancellation { signal.cancel() }
                continuation.resumeWith(runCatching { read(signal) })
            }
        }
        val leadIds = rows.mapNotNull { it.leadId }
        val leads = if (leadIds.isEmpty()) emptyMap() else {
            val entities = withContext(Dispatchers.IO) { database.trackDao().getTracksByIds(leadIds) }
            describe(entities).associateBy { it["id"] }
        }
        val next = offset.toLong() + rows.size
        return mapOf(
            "albums" to rows.map { row ->
                mapOf(
                    "id" to row.id, "title" to row.title, "albumArtist" to row.albumArtist, "year" to row.year,
                    "trackCount" to row.trackCount, "durationMs" to row.durationMs, "lead" to leads[row.leadId],
                )
            },
            "totalCount" to total,
            "nextOffset" to next.takeIf { it < total },
        )
    }

    /** The first read supplies the full heading, independent of the bounded row window. */
    suspend fun trackPage(albumKey: String, offset: Int, limit: Int): Map<String, Any?> = withContext(Dispatchers.IO) {
        require(offset >= 0 && limit in 1..200)
        val (rows, count, duration) = database.withTransaction {
            val (count, duration) = readStats(albumKey)
            Triple(trackWindow(albumKey, offset, limit), count, duration)
        }
        val next = offset + rows.size
        mapOf("tracks" to describe(rows), "totalCount" to count, "durationMs" to duration,
            "nextOffset" to next.takeIf { it < count && rows.isNotEmpty() })
    }

    suspend fun trackStats(albumKey: String) = withContext(Dispatchers.IO) { readStats(albumKey) }

    private fun readStats(albumKey: String): Pair<Int, Long> =
        database.query(SimpleSQLiteQuery(
            "SELECT COUNT(*), COALESCE(SUM(t.durationMs), 0) FROM visible_library_tracks t WHERE t.albumKey = ? AND $local",
            arrayOf(albumKey),
        )).use { cursor ->
            check(cursor.moveToFirst())
            cursor.getInt(0) to cursor.getLong(1)
        }

    /** Bounded initial playback queue. Larger albums continue via LibraryQueuePages. */
    suspend fun tracks(albumKey: String): List<Map<String, Any?>> =
        describe(trackWindow(albumKey, 0, maxAlbumTracks))

    suspend fun playlistTrackIds(albumKey: String) = withContext(Dispatchers.IO) {
        database.query(SimpleSQLiteQuery(
            "SELECT t.id FROM visible_library_tracks t WHERE t.albumKey = ? AND $local ORDER BY $trackOrder, t.id LIMIT 10001",
            arrayOf(albumKey),
        )).use { cursor -> buildList { while (cursor.moveToNext()) add(cursor.getString(0)) } }
    }

    suspend fun trackWindow(albumKey: String, offset: Int, limit: Int): List<LibraryTrackEntity> =
        withContext(Dispatchers.IO) {
            database.trackDao().queryTracks(SimpleSQLiteQuery(
                """SELECT t.* FROM visible_library_tracks t WHERE t.albumKey = ? AND $local
                    ORDER BY $trackOrder, t.id LIMIT ? OFFSET ?""",
                arrayOf<Any>(albumKey, limit, offset),
            ))
        }

    suspend fun isFavorite(albumKey: String): Boolean =
        repository.observeLikedAlbum(albumKey).first()
            ?: throw LibraryFailure("albumMissing", "Album is no longer available")

    // Album likes have their own Room table. Never infer them from, or rewrite, individual track likes.
    suspend fun setFavorite(albumKey: String, favorite: Boolean) {
        if (isFavorite(albumKey) != favorite) repository.setLikedAlbum(albumKey, favorite)
    }

    private data class AlbumRow(
        val id: String,
        val title: String,
        val albumArtist: String,
        val year: Int?,
        val trackCount: Int,
        val durationMs: Long,
        val leadId: String?,
    )

    private companion object {
        const val maxAlbumTracks = 1000
        const val local = "t.source IN ('mediastore', 'saf')"
        val trackOrder = """${LibraryAlbumDiscOrder.sql("t")},
            COALESCE(t.trackNumber, 0), t.title COLLATE NOCASE"""
    }
}
