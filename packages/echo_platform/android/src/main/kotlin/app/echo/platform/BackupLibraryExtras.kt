package app.echo.platform

import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.backupTrackReferences
import app.echo.android.data.matchLegacyLyricHashes
import app.echo.android.data.resolveBackupTrack
import app.echo.android.model.backup.EchoBackupLyrics
import app.echo.android.model.backup.EchoBackupTrackRef
import app.echo.android.model.library.EchoSavedTrackClip
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.first
import org.json.JSONArray
import org.json.JSONObject

internal data class BackupRange(val track: EchoBackupTrackRef, val label: String, val start: Long, val end: Long)
internal data class BackupAlbum(val key: String, val title: String, val artist: String, val year: Int?)
internal data class BackupExtras(val clips: List<BackupRange>, val albums: List<BackupAlbum>) {
    fun encodeClips() = JSONArray().apply {
        for (clip in clips) put(JSONObject().apply {
            put("title", clip.track.title)
            put("artist", clip.track.artist)
            putOpt("album", clip.track.album)
            putOpt("relativePath", clip.track.relativePath)
            put("durationMs", clip.track.durationMs)
            put("label", clip.label)
            put("startMs", clip.start)
            put("endMs", clip.end)
        })
    }

    fun encodeAlbums() = JSONArray().apply {
        for (album in albums) put(JSONObject().put("key", album.key).put("title", album.title)
            .put("artist", album.artist).putOpt("year", album.year))
    }

    companion object {
        fun decode(payload: JSONObject): BackupExtras {
            val ranges = payload.optJSONArray("mobileClips") ?: JSONArray()
            val albums = payload.optJSONArray("mobileAlbums") ?: JSONArray()
            require(ranges.length() <= 500 && albums.length() <= 100_000)
            return BackupExtras(List(ranges.length()) { index ->
                val row = ranges.getJSONObject(index)
                val start = row.getLong("startMs")
                val end = row.getLong("endMs")
                val label = row.getString("label").trim()
                val track = EchoBackupTrackRef(row.getString("title"), row.getString("artist"),
                    relativePath = row.optString("relativePath").takeIf(String::isNotBlank),
                    durationMs = row.getLong("durationMs"), album = row.optString("album").ifBlank { null })
                require(start >= 0 && end > start && end - start >= 500 && end <= track.durationMs && label.length in 1..100)
                BackupRange(track, label, start, end)
            }, List(albums.length()) { index ->
                val row = albums.getJSONObject(index)
                BackupAlbum(row.getString("key"), row.getString("title"), row.getString("artist"),
                    row.optInt("year").takeIf { it > 0 })
            })
        }
    }
}

internal data class BackupSelection(val trackId: String, val lyrics: EchoBackupLyrics)
internal data class MatchedExtras(
    val clips: List<Pair<EchoSavedTrackClip, EchoBackupTrackRef>>,
    val albums: Set<String>,
    val lyrics: List<BackupSelection>,
    val skipped: Int,
)

internal class BackupLibraryExtras(
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val tools: LocalLibraryTools,
    private val lyrics: LocalTrackLyrics,
) {
    suspend fun export(): Pair<BackupExtras, List<EchoBackupLyrics>> {
        val ranges = tools.clips.observe("").first()
        val selections = lyrics.backupSelections(repository::matchLegacyLyricHashes)
        val references = repository.backupTrackReferences((selections.keys + ranges.map { it.trackId }).toList())
        val rows = selections.mapNotNull { (id, value) ->
            val ref = references[id] ?: return@mapNotNull null
            EchoBackupLyrics(ref, value.first, value.second, lyrics.timingCalibration(id))
        }
        val clips = ranges.mapNotNull {
            val ref = references[it.trackId]?.takeIf { track -> it.isPlayable(track.durationMs) } ?: return@mapNotNull null
            BackupRange(ref, it.label, it.startMs, it.endMs)
        }
        val albums = database.query(SimpleSQLiteQuery(
            """SELECT s.albumKey, s.title, COALESCE(s.albumArtist, s.artist,''), s.year
                FROM library_liked_albums f JOIN library_album_summaries s ON f.albumKey = s.albumKey
                WHERE s.isRemote = 0 ORDER BY f.likedAtEpochMs, s.albumKey LIMIT 100001""",
        )).use { c ->
            buildList {
                while (c.moveToNext()) add(BackupAlbum(c.getString(0), c.getString(1), c.getString(2),
                    c.getInt(3).takeIf { it > 0 }))
            }
        }
        require(albums.size <= 100_000)
        return BackupExtras(clips, albums) to rows
    }

    suspend fun match(extras: BackupExtras, selections: List<EchoBackupLyrics>,
        resolved: Map<EchoBackupTrackRef, String?>): MatchedExtras {
        val existing = tools.clips.observe("").first().associateBy { Triple(it.trackId, it.startMs, it.endMs) }.toMutableMap()
        val clips = mutableListOf<Pair<EchoSavedTrackClip, EchoBackupTrackRef>>()
        for (entry in extras.clips) {
            val id = resolved[entry.track] ?: continue
            val row = database.trackDao().getTrackById(id) ?: continue
            val key = Triple(id, entry.start, entry.end)
            if (key in existing || existing.size >= 500) continue
            val clip = EchoSavedTrackClip("", id, entry.label, entry.start, entry.end, row.title)
            if (!clip.isPlayable(row.durationMs)) continue
            clips.add(clip to entry.track)
            existing[key] = clip
        }
        val albums = mutableSetOf<String>()
        for (album in extras.albums) {
            currentCoroutineContext().ensureActive()
            val ids = database.query(SimpleSQLiteQuery(
                """SELECT albumKey FROM library_album_summaries WHERE isRemote = 0 AND title = ?
                    AND COALESCE(albumArtist, artist, '') = ? AND (albumKey = ? OR ? = 0 OR year = ?)
                    ORDER BY albumKey = ? DESC LIMIT 2""",
                arrayOf<Any>(album.title, album.artist, album.key, album.year ?: 0, album.year ?: 0, album.key),
            )).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
            val resolved = ids.firstOrNull { it == album.key } ?: ids.singleOrNull()
            if (resolved != null) albums.add(resolved)
        }
        val seen = mutableSetOf<String>()
        val selected = selections.mapNotNull { selection ->
            val id = resolved[selection.track] ?: return@mapNotNull null
            if (!seen.add(id)) return@mapNotNull null
            try {
                val duration = database.trackDao().getTrackById(id)?.durationMs ?: return@mapNotNull null
                if (lyrics.canRestoreSelection(id, selection.documentJson, selection.userOffsetMs, selection.calibration, duration)) BackupSelection(id, selection)
                else null
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                null
            }
        }
        val skipped = extras.clips.size - clips.size + extras.albums.size - albums.size + selections.size - selected.size
        return MatchedExtras(clips, albums, selected, skipped)
    }

    suspend fun restoreSelections(plan: MatchedExtras): Int {
        var skipped = tools.restoreClips(plan.clips)
        for ((id, selection) in plan.lyrics) {
            currentCoroutineContext().ensureActive()
            try {
                val duration = database.trackDao().getTrackById(id)?.durationMs
                if (duration == null || repository.resolveBackupTrack(selection.track) != id ||
                    !lyrics.restoreSelection(id, selection.documentJson, selection.userOffsetMs, selection.calibration, duration)) skipped++
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                skipped++
            }
        }
        return skipped
    }
}
