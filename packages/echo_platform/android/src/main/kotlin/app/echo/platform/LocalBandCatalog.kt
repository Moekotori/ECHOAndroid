package app.echo.platform

import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.LibraryTrackEntity
import java.text.Normalizer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The directory lives in Flutter. Only probe the indexed credits supplied by
 * the current directory, never copy songs to a second catalog. */
internal class LocalBandCatalog(private val database: EchoLibraryDatabase) {
    private val spaces = Regex("\\s+")

    private fun key(name: String): String {
        require(name.isNotBlank() && name.length <= 512)
        return Normalizer.normalize(name.trim(), Normalizer.Form.NFKC).replace(spaces, " ").lowercase()
    }

    // UNION deduplicates a song credited to several aliases or to the same
    // artist in both the track and album fields. Both views use this relation.
    private fun matches(groups: Collection<List<String>>, conflicts: List<String>): Pair<String, Array<String>> {
        require(groups.size <= 256 && conflicts.size <= 16)
        val guarded = conflicts.associateBy(::key)
        val args = mutableListOf<String>()
        val values = buildList {
            groups.forEachIndexed { n, names ->
                require(names.size <= 64)
                for ((artistKey, name) in names.associateBy(::key)) {
                    args.add(artistKey)
                    val conflict = guarded[artistKey]
                    if (conflict == null) {
                        add("($n,?,NULL,0)")
                    } else {
                        // The Room artist index folds case. Compare the original tag
                        // only for a collision, also supporting a manual opt-in.
                        args.add(conflict)
                        add("($n,?,?,${if (name.trim() == conflict) 1 else 0})")
                    }
                }
            }
        }
        require(values.size in 1..800 && args.size <= 950)
        val sql = """
        WITH wanted(n, artistKey, conflict, exact) AS (VALUES ${values.joinToString()}),
        credits(n, trackId) AS (
            SELECT w.n, a.trackId FROM wanted w
            CROSS JOIN library_track_artists a ON a.artistKey = w.artistKey
            WHERE w.conflict IS NULL OR (trim(a.name) = w.conflict) = w.exact
            UNION
            SELECT w.n, t.id FROM wanted w
            CROSS JOIN library_tracks t ON t.normalizedAlbumArtist = w.artistKey
            WHERE w.conflict IS NULL OR (trim(t.albumArtist) = w.conflict) = w.exact
        )
        """
        return sql to args.toTypedArray()
    }
    private val local = """FROM credits c CROSS JOIN visible_library_tracks t ON t.id = c.trackId
        WHERE t.source IN ('mediastore','saf')"""

    suspend fun groups(
        groups: Map<String, List<String>>, conflicts: List<String> = emptyList(),
    ): Map<String, Any> = withContext(Dispatchers.IO) {
        val ids = groups.keys.toList()
        val (scope, args) = matches(groups.values, conflicts)
        val sql = scope + """
            SELECT c.n, COUNT(*), MAX(CASE WHEN t.artworkUri IS NOT NULL THEN t.id END)
            $local GROUP BY c.n
        """
        val entries = database.query(SimpleSQLiteQuery(sql, args)).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val id = ids[cursor.getInt(0)]
                    add(mapOf("id" to id, "title" to id, "subtitle" to "",
                        "count" to cursor.getInt(1), "coverId" to cursor.getString(2)))
                }
            }
        }
        mapOf("entries" to entries, "total" to entries.size)
    }

    suspend fun tracks(
        names: List<String>, page: Int, conflicts: List<String> = emptyList(),
    ): Pair<List<LibraryTrackEntity>, Int> =
        withContext(Dispatchers.IO) {
            require(page in 1..100_000)
            val (scope, args) = matches(listOf(names), conflicts)
            val offset = (page - 1) * 50
            database.withTransaction {
                val rows = database.trackDao().queryTracks(SimpleSQLiteQuery(
                    "$scope SELECT t.* $local ORDER BY t.title COLLATE NOCASE, t.id LIMIT 50 OFFSET ?",
                    arrayOf<Any>(*args, offset),
                ))
                val total = if (rows.size < 50 && (page == 1 || rows.isNotEmpty())) offset + rows.size
                else database.query(SimpleSQLiteQuery("$scope SELECT COUNT(*) $local", args)).use {
                    it.moveToFirst(); it.getInt(0)
                }
                rows to total
            }
        }

    /** Only for opt-in background identification. Keyset paging bounds each request. */
    suspend fun candidates(after: String): Map<String, Any> = withContext(Dispatchers.IO) {
        val entries = database.query(SimpleSQLiteQuery("""
            SELECT artistKey, name, trackCount FROM library_artist_summaries
            WHERE artistKey > ? AND trackCount > 0 ORDER BY artistKey LIMIT 64
        """, arrayOf(after))).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    add(mapOf("id" to cursor.getString(0), "title" to cursor.getString(1),
                        "subtitle" to "", "count" to cursor.getInt(2)))
                }
            }
        }
        mapOf("entries" to entries, "total" to entries.size)
    }
}
