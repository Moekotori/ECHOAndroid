package app.echo.platform

import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.observeTrackPlaylists
import app.echo.android.data.matchingSmartPlaylists
import app.echo.android.model.library.EchoPlaylist
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext

/** Folder names are labels, never filesystem paths. Empty branches disappear automatically. */
internal class PlaylistLayout(
    private val db: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val cover: (String, String?) -> String?,
) {
    private fun query(sql: String, vararg args: Any) = db.query(SimpleSQLiteQuery(sql, args))

    suspend fun folders(): List<String> = withContext(Dispatchers.IO) {
        query("""SELECT DISTINCT m.folder FROM mobile_playlist_layout m JOIN library_playlists p ON p.id=m.playlistId
            WHERE m.folder!='' ORDER BY m.folder COLLATE NOCASE""").use { c ->
            buildSet {
                while (c.moveToNext()) {
                    val parts = c.getString(0).split('/')
                    for (i in 1..parts.size) add(parts.take(i).joinToString("/"))
                }
            }.toList()
        }
    }

    suspend fun set(id: String, folder: String?, pinned: Boolean?) = db.withTransaction {
        val row = checkNotNull(db.playlistDao().getPlaylist(id))
        val playlist = EchoPlaylist(id, row.name, source = row.source)
        require(playlist.canEdit || playlist.isCustomSmartPlaylist)
        require(pinned == null || !playlist.isCustomSmartPlaylist)
        val path = folder?.split('/')?.map { it.trim() }?.filter { it.isNotBlank() }?.also { parts ->
            require(parts.size <= 6 && parts.all { it.length <= 60 && it != "." && it != ".." && it.none(Char::isISOControl) })
        }?.joinToString("/")
        val sql = db.openHelper.writableDatabase
        sql.execSQL("INSERT OR IGNORE INTO mobile_playlist_layout VALUES(?, '', 0)", arrayOf(id))
        path?.let { sql.execSQL("UPDATE mobile_playlist_layout SET folder=? WHERE playlistId=?", arrayOf(it, id)) }
        pinned?.let {
            sql.execSQL("UPDATE mobile_playlist_layout SET pinned=? WHERE playlistId=?", arrayOf<Any>(if (it) 1 else 0, id))
        }
        true
    }

    suspend fun describe(ids: List<String>): Map<String, Map<String, Any?>> = withContext(Dispatchers.IO) {
        buildMap {
            for (chunk in ids.distinct().chunked(400)) {
                query("""SELECT p.id,p.name,p.source,p.artworkUri,p.trackCount,m.folder,
                    CASE WHEN m.pinned=1 OR r.pinned=1 THEN 1 ELSE 0 END
                    FROM library_playlists p LEFT JOIN mobile_playlist_layout m ON m.playlistId=p.id
                    LEFT JOIN library_smart_rules r ON r.playlistId=p.id WHERE p.id IN (${chunk.joinToString { "?" }})""",
                    *chunk.toTypedArray()).use { c ->
                    while (c.moveToNext()) {
                        val row = EchoPlaylist(c.getString(0), c.getString(1), source = c.getString(2))
                        put(row.id, mapOf("id" to row.id, "title" to row.name, "subtitle" to "",
                            "editable" to (row.canEdit && !row.isFilePlaylist), "coverId" to cover(row.id, c.getString(3)),
                            "count" to c.getInt(4), "folder" to c.getString(5).orEmpty(), "pinned" to (c.getInt(6) == 1)))
                    }
                }
            }
        }
    }

    suspend fun containing(track: String) = withContext(Dispatchers.IO) {
        val direct = repository.observeTrackPlaylists(track).first().map { it.id }
        val ids = direct + repository.matchingSmartPlaylists(track)
        val rows = describe(ids)
        ids.distinct().mapNotNull { id ->
            if (id == EchoPlaylist.LikedSongsId) mapOf("id" to id, "title" to "", "subtitle" to "", "count" to 0)
            else rows[id]
        }
    }

    suspend fun pinned() = withContext(Dispatchers.IO) {
        val regular = query("""SELECT p.id FROM mobile_playlist_layout m JOIN library_playlists p ON p.id=m.playlistId
            WHERE m.pinned=1 ORDER BY p.updatedAtEpochMs DESC,p.id LIMIT 50""").use { c ->
            buildList { while (c.moveToNext()) add(c.getString(0)) }
        }
        val ids = regular + db.experienceDao().observeHomePins().first()
        val rows = describe(ids)
        ids.mapNotNull(rows::get)
    }
}
