package app.echo.platform

import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.LibraryPlaylistEntity
import app.echo.android.data.LibraryPlaylistPolicy
import app.echo.android.model.library.EchoPlaylist
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** Snapshots belong to the same Room transaction as the edit. Never remove audio files. */
internal class PlaylistHistory(private val db: EchoLibraryDatabase) {
    private val sql get() = db.openHelper.writableDatabase
    private val dao get() = db.playlistDao()

    private fun query(text: String, vararg args: Any) = db.query(SimpleSQLiteQuery(text, args))

    suspend fun <T> protect(id: String, reason: String, edit: suspend () -> T): T = db.withTransaction {
        val before = dao.getPlaylist(id) ?: throw LibraryFailure("playlistChanged", "Playlist unavailable")
        val playlist = EchoPlaylist(id, before.name, source = before.source)
        require(playlist.canEdit || playlist.isCustomSmartPlaylist)
        val rule = if (!playlist.isCustomSmartPlaylist) null else query(
            "SELECT * FROM library_smart_rules WHERE playlistId=?", id,
        ).use { c ->
            check(c.moveToFirst())
            JSONObject().also { row -> c.columnNames.forEachIndexed { i, name -> row.put(name, c.getString(i)) } }.toString()
        }
        val event = sql.compileStatement("""INSERT INTO mobile_playlist_history
            (playlistId,name,source,artwork,reason,created,expected,total,rule,folder,pinned)
            SELECT p.id,p.name,p.source,p.artworkUri,?,?,NULL,p.trackCount,?,COALESCE(m.folder,''),COALESCE(m.pinned,0)
            FROM library_playlists p LEFT JOIN mobile_playlist_layout m ON m.playlistId=p.id WHERE p.id=?""").use {
            it.bindString(1, reason)
            it.bindLong(2, System.currentTimeMillis())
            if (rule == null) it.bindNull(3) else it.bindString(3, rule)
            it.bindString(4, id)
            it.executeInsert().also { event -> check(event > 0) }
        }
        if (playlist.isFilePlaylist) {
            sql.execSQL("""INSERT INTO mobile_playlist_history_items(event,position,trackId,uriKey,duration,document)
                SELECT ?,position,id,uriKey,durationMs,document FROM file_playlist_entries WHERE playlistId=?""",
                arrayOf<Any>(event, id))
        } else if (rule == null) {
            sql.execSQL("""INSERT INTO mobile_playlist_history_items(event,position,trackId)
                SELECT ?,position,trackId FROM library_playlist_tracks WHERE playlistId=?""", arrayOf<Any>(event, id))
        }
        val result = edit()
        val after = dao.getPlaylist(id)
        when {
            after == null -> sql.execSQL("DELETE FROM mobile_playlist_layout WHERE playlistId=?", arrayOf(id))
            result == false || result == 0 -> forget(event)
            else -> {
                val revision = maxOf(after.updatedAtEpochMs, before.updatedAtEpochMs + 1)
                if (after.updatedAtEpochMs != revision) sql.execSQL(
                    "UPDATE library_playlists SET updatedAtEpochMs=? WHERE id=?", arrayOf<Any>(revision, id))
                sql.execSQL("UPDATE mobile_playlist_history SET expected=? WHERE event=?", arrayOf(revision, event))
            }
        }
        sql.execSQL("""DELETE FROM mobile_playlist_history WHERE event NOT IN
            (SELECT event FROM mobile_playlist_history ORDER BY event DESC LIMIT 30)""")
        sql.execSQL("""DELETE FROM mobile_playlist_history_items WHERE event NOT IN
            (SELECT event FROM mobile_playlist_history)""")
        result
    }

    suspend fun list() = withContext(Dispatchers.IO) {
        query("""SELECT h.event,h.name,h.reason,h.total,h.created,
            CASE WHEN h.expected IS p.updatedAtEpochMs THEN 0 ELSE 1 END, h.playlistId
            FROM mobile_playlist_history h LEFT JOIN library_playlists p ON p.id=h.playlistId
            ORDER BY h.event DESC LIMIT 30""").use { c ->
            buildList {
                while (c.moveToNext()) add(mapOf("event" to c.getLong(0), "title" to c.getString(1),
                    "reason" to c.getString(2), "count" to c.getInt(3), "time" to c.getLong(4), "changed" to (c.getInt(5) != 0), "id" to c.getString(6)))
            }
        }
    }

    private fun forget(event: Long) {
        sql.execSQL("DELETE FROM mobile_playlist_history_items WHERE event=?", arrayOf(event))
        sql.execSQL("DELETE FROM mobile_playlist_history WHERE event=?", arrayOf(event))
    }

    suspend fun discard(event: Long) = db.withTransaction { forget(event); true }

    suspend fun restore(event: Long, copyName: String?): String = db.withTransaction {
        val snapshot = query("SELECT * FROM mobile_playlist_history WHERE event=?", event).use { c ->
            if (!c.moveToFirst()) throw LibraryFailure("playlistChanged", "History expired")
            c.columnNames.associateWith { c.getString(c.getColumnIndexOrThrow(it)) }
        }
        val originalId = snapshot.getValue("playlistId")!!
        val current = dao.getPlaylist(originalId)
        val expected = snapshot["expected"]?.toLong()
        val rule = snapshot["rule"]?.let(::JSONObject)
        val files = snapshot["source"] == "file-playlist"
        val now = maxOf(System.currentTimeMillis(), (current?.updatedAtEpochMs ?: 0L) + 1)
        if (copyName == null && current?.updatedAtEpochMs != expected) {
            throw LibraryFailure("playlistChanged", "Playlist has newer edits")
        }
        val id = when {
            copyName == null -> originalId
            files -> "files:${UUID.randomUUID()}"
            rule != null -> "local:rule:${UUID.randomUUID()}"
            else -> "local:$now:${UUID.randomUUID()}"
        }
        val name = if (copyName == null) snapshot.getValue("name")!!
            else requireNotNull(LibraryPlaylistPolicy.normalizeName(copyName))
        if (files && dao.getPlaylist(id) == null) require(dao.getPlaylistIdsFromSource("file-playlist").size < 100)
        val count = query("SELECT COUNT(*) FROM mobile_playlist_history_items WHERE event=?", event)
            .use { it.moveToFirst(); it.getInt(0) }
        if (!files && rule == null) {
            val missing = query("""SELECT 1 FROM mobile_playlist_history_items h LEFT JOIN library_tracks t ON t.id=h.trackId
                WHERE h.event=? AND t.id IS NULL LIMIT 1""", event).use { it.moveToFirst() }
            if (missing) throw LibraryFailure("playlistHistoryMissing", "Restore the missing library tracks first")
        }
        if (current == null || copyName != null) {
            dao.upsertPlaylist(LibraryPlaylistEntity(id, name, snapshot.getValue("source")!!, snapshot["artwork"], count, now))
            sql.execSQL("INSERT OR REPLACE INTO mobile_playlist_layout VALUES(?,?,?)",
                arrayOf<Any>(id, snapshot["folder"].orEmpty(), if (copyName == null) snapshot["pinned"]!!.toInt() else 0))
        }
        when {
            rule != null -> {
                val columns = query("SELECT * FROM library_smart_rules LIMIT 0").use { it.columnNames.filter(rule::has) }
                rule.put("playlistId", id)
                if (copyName != null || db.experienceDao().homePinCount() >= 8) rule.put("pinned", 0)
                sql.execSQL("INSERT INTO library_smart_rules (${columns.joinToString()}) VALUES (${columns.joinToString { "?" }})",
                    columns.map { rule.getString(it) }.toTypedArray())
            }
            files -> {
                dao.deleteFileEntries(id)
                sql.execSQL("""INSERT INTO file_playlist_entries(id,playlistId,position,uriKey,durationMs,document)
                    SELECT ? || uriKey,?,position,uriKey,duration,document FROM mobile_playlist_history_items WHERE event=?""",
                    arrayOf<Any>("file:${id.removePrefix("files:")}:", id, event))
                sql.execSQL("UPDATE library_playlists SET trackCount=?, updatedAtEpochMs=? WHERE id=?", arrayOf<Any>(count, now, id))
            }
            else -> {
                dao.deletePlaylistTracks(id)
                sql.execSQL("""INSERT INTO library_playlist_tracks(playlistId,trackId,position)
                    SELECT ?,trackId,position FROM mobile_playlist_history_items WHERE event=?""", arrayOf<Any>(id, event))
                dao.refreshMembershipSummary(id, now)
            }
        }
        forget(event)
        id
    }
}
