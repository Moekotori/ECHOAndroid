package app.echo.platform

import app.echo.android.data.localTrackFilterPredicate
import app.echo.android.model.library.LibraryTrackFilter
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.escapeSqlLikeArgument
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Uses the stable Room folder path so going back or refreshing preserves the open folder. */
internal class LocalFolderCatalog(private val database: EchoLibraryDatabase) {
    suspend fun groups(
        kind: String, page: Int, query: String, sort: String, descending: Boolean, filter: LibraryTrackFilter?,
    ): Map<String, Any> = withContext(Dispatchers.IO) {
        database.withTransaction {
            val artist = kind == "artists"
            if (!artist && filter?.isActive != true) {
                return@withTransaction folderSummaries(page, query, sort, descending)
            }
            val key = if (artist) "s.artistKey" else "COALESCE(library_tracks.relativePath, '')"
            val title = if (artist) "s.name" else key
            val tracks = "visible_library_tracks AS library_tracks"
            // Filter summary names before walking the indexed credits of each matching artist.
            val tables = when {
                artist && query.isNotBlank() -> """library_artist_summaries s
                    CROSS JOIN library_track_artists a ON a.artistKey = s.artistKey
                    CROSS JOIN $tracks ON library_tracks.id = a.trackId"""
                artist -> """$tracks JOIN library_track_artists a ON a.trackId = library_tracks.id
                    JOIN library_artist_summaries s ON s.artistKey = a.artistKey"""
                else -> tracks
            }
            val args = mutableListOf<Any>()
            val search = browseTerms(query).joinToString("") { term ->
                val pattern = "%${escapeSqlLikeArgument(term)}%"
                args.add(pattern)
                if (artist) args.add(pattern)
                if (artist) " AND (s.name LIKE ? ESCAPE '\\' OR s.pinyinName LIKE ? ESCAPE '\\')"
                else " AND $key LIKE ? ESCAPE '\\'"
            }
            val (predicate, filterArgs) = filter?.let(::localTrackFilterPredicate) ?: ("" to emptyList())
            if (artist && sort == "name" && predicate.isEmpty()) {
                return@withTransaction artistNames(page, search, args, descending)
            }
            args.addAll(filterArgs)
            val from = """FROM $tables
                WHERE library_tracks.source IN ('mediastore','saf') $search $predicate"""
            val order = when (sort) {
                "name" -> "label COLLATE NOCASE"
                "count" -> "n"
                "duration" -> "SUM(library_tracks.durationMs)"
                else -> throw IllegalArgumentException("Unknown group order")
            } + (if (descending) " DESC" else " ASC")
            val entries = groupEntries(
                """SELECT $key AS groupKey, $title AS label, COUNT(*) AS n,
                    MAX(CASE WHEN library_tracks.artworkUri IS NOT NULL THEN library_tracks.id END)
                    $from GROUP BY $key ORDER BY $order, groupKey LIMIT $pageSize OFFSET ?""",
                (args + offset(page)).toTypedArray(),
                artist,
            )
            val total = if (entries.size < pageSize && (page == 1 || entries.isNotEmpty())) offset(page) + entries.size
                else database.query(SimpleSQLiteQuery("SELECT COUNT(DISTINCT $key) $from", args.toTypedArray())).use {
                    it.moveToFirst(); it.getInt(0)
                }
            mapOf("total" to total, "entries" to entries)
        }
    }

    // Summary counts also include remote sources. Page local names first, then aggregate
    // just those credits, retaining the same cover selection and local count as filtered views.
    private fun artistNames(page: Int, search: String, args: List<Any>, descending: Boolean): Map<String, Any> {
        val credits = """library_track_artists a JOIN visible_library_tracks t ON t.id=a.trackId
            AND t.source IN ('mediastore','saf')"""
        val scope = """FROM library_artist_summaries s WHERE 1=1 $search
            AND EXISTS (SELECT 1 FROM $credits WHERE a.artistKey=s.artistKey)"""
        val order = "s.name COLLATE NOCASE ${if (descending) "DESC" else "ASC"}, s.artistKey"
        val start = offset(page)
        val entries = groupEntries(
            """SELECT s.artistKey, s.name, COUNT(*),
                MAX(CASE WHEN t.artworkUri IS NOT NULL THEN t.id END)
                FROM (SELECT s.artistKey, s.name $scope ORDER BY $order LIMIT $pageSize OFFSET ?) s
                CROSS JOIN library_track_artists a ON a.artistKey=s.artistKey
                CROSS JOIN visible_library_tracks t ON t.id=a.trackId AND t.source IN ('mediastore','saf')
                GROUP BY s.artistKey ORDER BY $order""",
            (args + start).toTypedArray(), true,
        )
        val total = if (entries.size < pageSize && (start == 0 || entries.isNotEmpty())) start + entries.size
            else database.query(SimpleSQLiteQuery("SELECT COUNT(*) $scope", args.toTypedArray())).use {
                it.moveToFirst(); it.getInt(0)
            }
        return mapOf("entries" to entries, "total" to total)
    }

    private fun folderSummaries(page: Int, query: String, sort: String, descending: Boolean): Map<String, Any> {
        val terms = browseTerms(query)
        val where = terms.joinToString("") { " AND folderKey LIKE ? ESCAPE '\\'" }
        val args = terms.map { "%${escapeSqlLikeArgument(it)}%" }.toTypedArray()
        val sortColumn = when (sort) {
            "name" -> "folderKey COLLATE NOCASE"
            "count" -> "trackCount"
            "duration" -> "durationMs"
            else -> throw IllegalArgumentException("Unknown group order")
        }
        val order = "$sortColumn ${if (descending) "DESC" else "ASC"}, folderKey"
        val entries = groupEntries(
            """SELECT s.folderKey, s.folderKey, s.trackCount,
                CASE WHEN s.folderKey = '' THEN (
                    SELECT MAX(t.id) FROM library_tracks t WHERE $local AND t.artworkUri IS NOT NULL
                    AND (t.relativePath = '' OR t.relativePath IS NULL)
                ) ELSE (
                    SELECT MAX(t.id) FROM library_tracks t WHERE $local AND t.artworkUri IS NOT NULL
                    AND t.relativePath = s.folderKey
                ) END
                FROM (SELECT folderKey, trackCount, durationMs FROM library_folder_summaries
                    WHERE 1 = 1 $where ORDER BY $order LIMIT $pageSize OFFSET ?) s
                ORDER BY $order""",
            arrayOf<Any>(*args, offset(page)),
            artist = false,
        )
        val total = if (entries.size < pageSize && (page == 1 || entries.isNotEmpty())) offset(page) + entries.size
            else scalarCount("SELECT COUNT(*) FROM library_folder_summaries WHERE 1 = 1 $where", args)
        return mapOf("total" to total, "entries" to entries)
    }

    private fun groupEntries(sql: String, args: Array<Any>, artist: Boolean): List<Map<String, Any?>> =
        database.query(SimpleSQLiteQuery(sql, args)).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val id = cursor.getString(0)
                    val label = cursor.getString(1)
                    add(mapOf("id" to id, "title" to if (artist) label else label.trimEnd('/').substringAfterLast('/'),
                        "subtitle" to if (artist) "" else label, "count" to cursor.getInt(2), "coverId" to cursor.getString(3)))
                }
            }
        }

    suspend fun tracks(page: Int, query: String, folder: String): Pair<List<LibraryTrackEntity>, Int> =
        withContext(Dispatchers.IO) {
            database.withTransaction {
                val terms = browseTerms(query)
                val conditions = terms.joinToString("") {
                    """ AND (t.title LIKE ? ESCAPE '\' OR t.artist LIKE ? ESCAPE '\'
                        OR t.album LIKE ? ESCAPE '\' OR t.fileName LIKE ? ESCAPE '\'
                        OR t.pinyinTitle LIKE ? ESCAPE '\' OR t.pinyinArtist LIKE ? ESCAPE '\')"""
                }
                val from = "FROM library_tracks t WHERE $local AND ${folderPredicate(folder)} $conditions"
                val args = (listOf(folder) + terms.flatMap { term -> List(6) { "%${escapeSqlLikeArgument(term)}%" } }).toTypedArray()
                val rows = database.trackDao().queryTracks(SimpleSQLiteQuery(
                    "SELECT t.* $from ORDER BY t.title COLLATE NOCASE, t.id LIMIT $pageSize OFFSET ?", args + offset(page).toString(),
                ))
                val total = if (rows.size < pageSize && (page == 1 || rows.isNotEmpty())) offset(page) + rows.size
                    else scalarCount("SELECT COUNT(*) $from", args)
                rows to total
            }
        }

    suspend fun position(folder: String, id: String): Pair<Int, Long>? = withContext(Dispatchers.IO) {
        val folderScope = folderPredicate(folder)
        database.query(SimpleSQLiteQuery(
            """SELECT (SELECT COUNT(*) FROM library_tracks t WHERE $local
                 AND $folderScope
                 AND (t.title COLLATE NOCASE < picked.title OR
                     (t.title COLLATE NOCASE = picked.title AND t.id < picked.id))), picked.durationMs
                 FROM (SELECT t.id, t.title, t.durationMs FROM library_tracks t
                   WHERE t.id = ? AND $local AND $folderScope) picked""",
            arrayOf(folder, id, folder),
        )).use { if (it.moveToFirst()) it.getInt(0) to it.getLong(1) else null }
    }

    private fun folderPredicate(folder: String): String =
        if (folder.isEmpty()) "(t.relativePath = ? OR t.relativePath IS NULL)" else "t.relativePath = ?"

    private fun scalarCount(sql: String, args: Array<String>): Int =
        database.query(SimpleSQLiteQuery(sql, args)).use {
            if (it.moveToFirst()) it.getInt(0) else 0
        }

    private fun offset(page: Int): Int {
        require(page in 1..100_000)
        return (page - 1) * pageSize
    }

    private companion object {
        const val pageSize = 50
        const val local = """t.source IN ('mediastore', 'saf')
            AND NOT EXISTS (SELECT 1 FROM library_hidden_tracks h WHERE h.trackId = t.id)"""
    }
}
