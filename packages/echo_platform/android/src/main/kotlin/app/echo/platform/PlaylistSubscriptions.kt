package app.echo.platform

import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibraryPlaylistTrackEntity
import app.echo.android.data.uniqueSyncMatch
import app.echo.android.model.connect.EchoSyncTrackRef
import app.echo.android.model.library.EchoPlaylist
import app.echo.android.model.library.PlaylistImportLimits
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** Positive member IDs belong to sync. 0 is an existing user entry, -1 a
 * deliberate removal. The deletion trigger runs even for edits made elsewhere. */
internal class PlaylistSubscriptions(
    private val db: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val history: PlaylistHistory,
) {
    private val sql get() = db.openHelper.writableDatabase
    private val dao get() = db.playlistDao()
    private fun query(text: String, vararg args: Any) = db.query(SimpleSQLiteQuery(text, args))
    private fun execute(text: String, vararg args: Any) = sql.execSQL(text, args)
    private fun changed(): Nothing = throw LibraryFailure("playlistChanged", "Playlist or subscription changed")
    private fun full(): Nothing = throw LibraryFailure("playlistTooLarge", "Playlist capacity exceeded")

    @Suppress("UNCHECKED_CAST")
    private fun <T> Map<*, *>.argument(name: String): T? = this[name] as? T

    suspend fun call(call: Map<*, *>): Any? = withContext(Dispatchers.IO) {
        val operation = requireNotNull(call.argument<String>("action"))
        val id = call.argument<String>("playlistId")
        if (operation == "match") {
            val tracks = requireNotNull(call.argument<List<Map<String, Any?>>>("tracks"))
            require(tracks.size <= 100)
            return@withContext tracks.map { song ->
                currentCoroutineContext().ensureActive()
                val title = (song["title"] as? String).orEmpty()
                val artist = (song["artist"] as? String).orEmpty()
                val length = (song["durationMs"] as? Number)?.toLong() ?: 0L
                if (title.isBlank() || artist.isBlank() || length < 0) null
                else repository.uniqueSyncMatch(EchoSyncTrackRef(title, artist, song["album"] as? String, length))?.id
            }
        }
        db.withTransaction {
            if (operation == "list") return@withTransaction list(id)
            val playlist = dao.getPlaylist(requireNotNull(id)) ?: changed()
            val target = EchoPlaylist(playlist.id, playlist.name, source = playlist.source)
            require(target.canEdit && !target.isFilePlaylist && !id.startsWith("local:rule:"))
            if (operation == "add") {
                fun text(key: String) = requireNotNull(call.argument<String>(key)).also { require(it.length <= 1024) }
                val kind = text("kind")
                val account = text("account")
                val source = text("sourceId")
                val label = text("label")
                require(kind in setOf("folder", "pc", "navidrome", "plugin") && label.isNotBlank())
                if (kind != "folder") require(account.isNotBlank() && source.isNotBlank())
                val saved = list(id)
                if (saved.none { it["kind"] == kind && it["account"] == account && it["sourceId"] == source }) {
                    if (saved.size >= 16 || list(null).size >= 128) full()
                    execute("""INSERT INTO mobile_subscriptions
                        (playlistId,kind,account,sourceId,label,automatic,version,lastRun,status,added,removed,missed,kept)
                        VALUES(?,?,?,?,?,?,1,0,'new',0,0,0,0)""", id,kind,account,source,label,
                        if (call.argument<Boolean>("automatic")==true) 1 else 0)
                }
                return@withTransaction list(id)
            }
            val key = requireNotNull(call.argument<Number>("key")).toLong()
            val source = list(id).singleOrNull { it["key"] == key } ?: changed()
            if (source["version"] != call.argument<Number>("version")?.toLong()) changed()
            when (operation) {
                "auto" -> execute("UPDATE mobile_subscriptions SET automatic=?,version=version+1 WHERE id=?",
                    if (call.argument<Boolean>("automatic")==true) 1 else 0, key)
                "detach" -> {
                    // Keep playlist contents. Entries no longer claimed by anyone become manual.
                    execute("DELETE FROM mobile_subscription_songs WHERE subscription=?", key)
                    execute("DELETE FROM mobile_subscriptions WHERE id=?", key)
                    release(id)
                }
                "failure" -> execute("""UPDATE mobile_subscriptions SET status='unavailable',
                    version=version+1,lastRun=?,added=0,removed=0 WHERE id=?""", System.currentTimeMillis(),key)
                "apply" -> {
                    if (playlist.updatedAtEpochMs != call.argument<Number>("revision")?.toLong()) changed()
                    val ids = requireNotNull(call.argument<List<String>>("trackIds"))
                    val missed = requireNotNull(call.argument<Int>("missed"))
                    require(ids.size <= PlaylistImportLimits.MaxEntries && missed >= 0)
                    apply(id,key,playlist.updatedAtEpochMs,ids.distinct(),missed,
                        call.argument<Boolean>("complete") == true && missed == 0)
                }
                else -> throw IllegalArgumentException()
            }
            list(id)
        }
    }

    private fun list(id: String?): List<Map<String,Any>> {
        val filter = if (id == null) "" else " WHERE s.playlistId=?"
        val args = if (id == null) emptyArray() else arrayOf<Any>(id)
        return query("""SELECT s.id,s.playlistId,s.kind,s.account,s.sourceId,s.label,s.automatic,s.version,
            s.lastRun,s.status,s.added,s.removed,s.missed,s.kept,p.updatedAtEpochMs,p.name
            FROM mobile_subscriptions s JOIN library_playlists p ON p.id=s.playlistId$filter ORDER BY s.id""", *args).use { c ->
            buildList {
                while (c.moveToNext()) add(mapOf(
                    "key" to c.getLong(0), "playlistId" to c.getString(1), "kind" to c.getString(2),
                    "account" to c.getString(3), "sourceId" to c.getString(4), "label" to c.getString(5),
                    "automatic" to (c.getInt(6)!=0), "version" to c.getLong(7), "lastRun" to c.getLong(8),
                    "status" to c.getString(9), "added" to c.getInt(10), "removed" to c.getInt(11),
                    "missed" to c.getInt(12), "kept" to c.getInt(13), "revision" to c.getLong(14),
                    "playlistName" to c.getString(15),
                ))
            }
        }
    }

    // A manual exclusion belongs to the target playlist, even if a source drops
    // the track for a time. Forget exclusions once the last source is detached.
    private fun release(id: String) = execute("""DELETE FROM mobile_subscription_members WHERE playlistId=?
        AND (member != -1 OR NOT EXISTS(SELECT 1 FROM mobile_subscriptions WHERE playlistId=?))
        AND trackId NOT IN (SELECT t.trackId FROM mobile_subscription_songs t JOIN mobile_subscriptions s
        ON t.subscription=s.id WHERE s.playlistId=?)""",id,id,id)

    private suspend fun apply(id:String, key:Long, revision:Long, incoming:List<String>, missed:Int, complete:Boolean) {
        val live = incoming.chunked(400).flatMap { chunk ->
            query("""SELECT id FROM visible_library_tracks WHERE source IN ('saf','mediastore')
                AND id IN (${chunk.joinToString { "?" }})""", *chunk.toTypedArray()).use { c ->
                buildList { while(c.moveToNext()) add(c.getString(0)) }
            }
        }.toSet()
        if (live.size != incoming.size) changed()
        val prior = query("SELECT trackId FROM mobile_subscription_songs WHERE subscription=?",key).use { c ->
            buildSet { while(c.moveToNext()) add(c.getString(0)) }
        }
        val dropped = if (complete) prior - live else emptySet()
        val added = incoming.filterNot(prior::contains)
        if (prior.size - dropped.size + added.size > PlaylistImportLimits.MaxEntries) full()
        editSongs("DELETE FROM mobile_subscription_songs WHERE subscription=? AND trackId=?", key, dropped)
        editSongs("INSERT INTO mobile_subscription_songs(subscription,trackId) VALUES(?,?)", key, added)

        val desired = query("""SELECT DISTINCT t.trackId FROM mobile_subscription_songs t
            JOIN mobile_subscriptions s ON s.id=t.subscription WHERE s.playlistId=?""",id).use { c ->
            buildSet { while(c.moveToNext()) add(c.getString(0)) }
        }
        val owners = query("SELECT trackId,member FROM mobile_subscription_members WHERE playlistId=?",id).use { c ->
            buildMap { while(c.moveToNext()) put(c.getString(0),c.getLong(1)) }
        }
        val members = query("SELECT rowid,trackId FROM library_playlist_tracks WHERE playlistId=?",id).use { c ->
            buildMap { while(c.moveToNext()) put(c.getLong(0),c.getString(1)) }
        }
        val existing = members.values.toHashSet()
        val remove = owners.filter { (track,member) ->
            complete && track !in desired && member > 0 && members[member] == track
        }
        val append = incoming.filter { it !in existing && it !in owners }
        if (members.size - remove.size + append.size > PlaylistImportLimits.MaxEntries) full()
        release(id)
        if (remove.isNotEmpty() || append.isNotEmpty()) {
            history.protect(id,"subscription") {
                sql.compileStatement("DELETE FROM library_playlist_tracks WHERE playlistId=? AND rowid=? AND trackId=?").use { q ->
                    for ((track,member) in remove) {
                        q.bindString(1,id); q.bindLong(2,member); q.bindString(3,track)
                        check(q.executeUpdateDelete()==1)
                    }
                }
                val start = dao.lastPosition(id) + 1
                append.mapIndexed { index, track -> LibraryPlaylistTrackEntity(id,track,start+index) }
                    .chunked(400).forEach { dao.insertPlaylistTracks(it) }
                dao.refreshMembershipSummary(id,maxOf(System.currentTimeMillis(),revision+1))
                true
            }
        }
        // Register pre-existing tracks as user-owned and fetched tracks by their
        // exact occurrence ID. Never take ownership of a pre-existing duplicate.
        if (added.isNotEmpty() || append.isNotEmpty()) {
            val created = append.toHashSet()
            val rows = query("SELECT rowid,trackId FROM library_playlist_tracks WHERE playlistId=?",id).use { c ->
                buildMap { while(c.moveToNext()) put(c.getString(1),c.getLong(0)) }
            }
            sql.compileStatement("INSERT OR IGNORE INTO mobile_subscription_members VALUES(?,?,?)").use { q ->
                for (track in incoming) {
                    if (track in owners) continue
                    q.bindString(1,id); q.bindString(2,track)
                    q.bindLong(3,if(track in created) rows.getValue(track) else 0L)
                    q.executeInsert()
                }
            }
        }
        val kept = incoming.count { it !in existing && it in owners }
        val status = when {
            !complete -> "partial"
            remove.isEmpty() && append.isEmpty() -> "unchanged"
            else -> "ok"
        }
        execute("""UPDATE mobile_subscriptions SET version=version+1,lastRun=?,status=?,
            added=?,removed=?,missed=?,kept=? WHERE id=?""",
            System.currentTimeMillis(),status,append.size,remove.size,missed,kept,key)
    }

    private fun editSongs(statement:String,key:Long,tracks:Collection<String>) {
        if (tracks.isEmpty()) return
        sql.compileStatement(statement).use { q ->
            q.bindLong(1,key)
            for(track in tracks) {
                q.bindString(2,track)
                q.execute()
            }
        }
    }
}
