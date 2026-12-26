package app.echo.platform

import android.content.Context
import android.util.AtomicFile
import app.echo.android.connect.EchoPersonalStateCodec
import app.echo.android.connect.stateJson
import app.echo.android.connect.syncCollection
import app.echo.android.connect.syncJson
import app.echo.android.connect.syncState
import app.echo.android.connect.syncTracks
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.applyPersonalStateRecords
import app.echo.android.data.hiddenTrackIds
import app.echo.android.data.matchPersonalStateTrack
import app.echo.android.data.missingSyncTrackIndices
import app.echo.android.data.personalStateRecords
import app.echo.android.data.protectHiddenSyncMembers
import app.echo.android.data.replaceSyncState
import app.echo.android.data.syncCollections
import app.echo.android.data.syncExportBatch
import app.echo.android.data.syncImportBatch
import app.echo.android.data.syncSnapshot
import app.echo.android.lyrics.ImportedLyricsStore
import app.echo.android.model.connect.*
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

internal class EchoLocalSync(context: Context, private val repository: EchoLibraryRepository) {
    private val ledger = File(context.filesDir, "library-sync")
    private val lyrics = ImportedLyricsStore(context.applicationContext)
    private val operation = Mutex()

    suspend fun call(operation: String, payload: String): String = withContext(Dispatchers.IO) {
        this@EchoLocalSync.operation.withLock {
            val body = JSONObject(payload)
            when (operation) {
                "list" -> {
                    val offset = body.optInt("offset", 0)
                    val limit = body.optInt("limit", 200).coerceIn(1, 500)
                    val rows = repository.syncCollections(offset, limit + 1)
                    JSONObject().put("version", 1).put("collections", JSONArray(rows.take(limit).map { it.syncJson() }))
                        .apply { if (rows.size > limit) put("nextOffset", offset + limit) }
                }
                "snapshot" -> repository.syncSnapshot(body.getString("key")).stateJson()
                "tracks" -> repository.syncExportBatch(
                    body.getJSONObject("collection").syncCollection(),
                    body.getInt("offset"),
                ).syncJson(true)
                "merge" -> repository.syncImportBatch(
                    EchoSyncBatch(body.getJSONObject("collection").syncCollection(), body.syncTracks()),
                    body.getBoolean("preview"),
                ).let {
                    JSONObject().put("matched", it.matched).put("skipped", it.skipped)
                }
                "replace" -> repository.replaceSyncState(
                    body.getString("expectedRevision"), body.getJSONObject("desired").syncState(),
                    preserveOccurrences = body.optBoolean("preserveOccurrences", true),
                ).let {
                    JSONObject().put("matched", it.matched).put("missing", it.missing)
                        .put("keptExisting", it.keptExisting).put("revision", it.revision)
                }
                "missingTracks" -> JSONObject().put("indices", JSONArray(repository.missingSyncTrackIndices(body.syncTracks())))
                "plan" -> {
                    val phone = body.getJSONObject("phone").syncState()
                    val pc = body.getJSONObject("pc").syncState()
                    require(phone.key == pc.key) // syncState validates each input independently.
                    val remembered = readLedger(body.getString("peer")).optJSONObject(phone.key)?.let {
                        EchoSyncBaseline(it.getJSONObject("phone").syncState(), it.getJSONObject("pc").syncState())
                    }
                    val draft = EchoSyncReconcile.draft(phone, pc, remembered)
                    val choice = body.optString("choice").takeUnless(String::isEmpty)?.let(EchoSyncChoice::valueOf)
                    val (wantedPhone, proposedPc) = EchoSyncReconcile.resolve(draft, choice)
                    val wantedPc = repository.protectHiddenSyncMembers(pc, proposedPc)
                    JSONObject().put("conflict", draft.conflict)
                        .put("tooLarge", wantedPhone.tracks.size > 10000 || wantedPc.tracks.size > 10000)
                        .put("keptExisting", wantedPc != proposedPc)
                        .put("phoneChanged", !EchoSyncReconcile.same(phone, wantedPhone))
                        .put("pcChanged", !EchoSyncReconcile.same(pc, wantedPc))
                        .put("phone", wantedPhone.stateJson()).put("pc", wantedPc.stateJson())
                }
                "remember" -> remember(body)
                "personal" -> EchoPersonalStateCodec.encode(personalSnapshot())
                "applyPersonal" -> applyPersonal(body)
                "matchPersonal" -> {
                    val row = body.getJSONObject("track")
                    val track = repository.matchPersonalStateTrack(EchoSyncTrackRef(
                        row.getString("title"), row.getString("artist"),
                        if (row.isNull("album")) null else row.getString("album"), row.getLong("durationMs"),
                    ))
                    JSONObject().put("id", track?.id ?: JSONObject.NULL)
                        .put("durationMs", track?.durationMs ?: 0L)
                }
                "lyricsOffset" -> JSONObject().put("offsetMs", lyrics.lyricsOffsetForTrack(body.getString("id")))
                else -> error("Unknown Echo Link sync operation")
            }.toString()
        }
    }

    private fun ledgerFile(peer: String): AtomicFile {
        require(peer.length in 1..512)
        val key = MessageDigest.getInstance("SHA-256").digest(peer.toByteArray())
            .joinToString("") { "%02x".format(it) }
        return AtomicFile(File(ledger, "flutter-$key.json"))
    }

    private fun readLedger(peer: String): JSONObject {
        val file = ledgerFile(peer)
        if (!file.baseFile.exists()) return JSONObject()
        require(file.baseFile.length() <= 8 * 1024 * 1024)
        return JSONObject(file.openRead().bufferedReader().use { it.readText() })
    }

    private fun remember(body: JSONObject): JSONObject {
        val peer = body.getString("peer")
        val phone = body.getJSONObject("phone")
        val pc = body.getJSONObject("pc")
        val key = phone.getString("key")
        require(key == pc.getString("key"))
        // A late snapshot must never supersede a reviewed state or a write receipt.
        require(phone.getString("revision") == body.getString("expectedPhoneRevision"))
        require(pc.getString("revision") == body.getString("expectedPcRevision"))
        val all = readLedger(peer)
        all.remove(key)
        all.put(key, JSONObject().put("phone", phone).put("pc", pc))
        var encoded = all.toString().toByteArray()
        while (encoded.size > 8 * 1024 * 1024) {
            all.remove(all.keys().next())
            encoded = all.toString().toByteArray()
        }
        ledger.mkdirs()
        val file = ledgerFile(peer)
        val output = file.startWrite()
        try {
            output.write(encoded)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
        return JSONObject()
    }

    private suspend fun personalSnapshot(): EchoPersonalState {
        val records = repository.personalStateRecords()
        val offsets = lyrics.offsetsForSync()
        val hidden = repository.hiddenTrackIds(offsets.keys.toList())
        val tracks = offsets.keys.filterNot(hidden::contains).chunked(256)
            .flatMap { repository.tracksByIds(it) }.associateBy { it.id }
        var state = EchoPersonalStatePolicy.portable(records.copy(lyricsOffsets = offsets.mapNotNull { (id, value) ->
            tracks[id]?.let { EchoPersonalLyricsOffset(EchoSyncTrackRef(it.title, it.artist, it.album, it.durationMs), value) }
        }))
        while (EchoPersonalStateCodec.encode(state).toString().toByteArray().size > EchoPersonalStateLimits.MaxBytes - 1024) {
            state = when {
                state.history.isNotEmpty() -> state.copy(history = state.history.take(state.history.size * 3 / 4))
                state.bookmarks.isNotEmpty() -> state.copy(bookmarks = state.bookmarks.take(state.bookmarks.size * 3 / 4))
                else -> state.copy(lyricsOffsets = state.lyricsOffsets.take(state.lyricsOffsets.size * 3 / 4))
            }
        }
        return state.copy(revision = EchoPersonalStateCodec.revision(state))
    }

    private suspend fun applyPersonal(body: JSONObject): JSONObject {
        val current = personalSnapshot()
        check(current.revision == body.getString("expectedRevision")) { "Personal state changed after preview" }
        val state = EchoPersonalStateCodec.decode(body.getJSONObject("state"))
        val imported = repository.applyPersonalStateRecords(state)
        var offsets = 0
        var missing = imported.missing
        for (offset in state.lyricsOffsets) {
            val track = repository.matchPersonalStateTrack(offset.track)
            if (track == null) {
                missing++
                continue
            }
            val existing = current.lyricsOffsets.firstOrNull {
                it.track == EchoSyncTrackRef(track.title, track.artist, track.album, track.durationMs)
            }?.offsetMs ?: 0L
            lyrics.setLyricsOffsetIfUnchanged(track.id, existing, offset.offsetMs)
            offsets++
        }
        return JSONObject().put("historyAdded", imported.historyAdded).put("bookmarksApplied", imported.bookmarksApplied)
            .put("offsetsApplied", offsets).put("missing", missing).put("unsupportedBookmarks", imported.unsupportedBookmarks)
    }
}
