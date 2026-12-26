package app.echo.platform

import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.LibraryBookmarkEntity
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.SavedTrackClipStore
import app.echo.android.data.hiddenTrackIds
import app.echo.android.data.migrateLegacyBookmarkRanges
import app.echo.android.data.searchMoments
import app.echo.android.data.toEchoTrack
import app.echo.android.model.library.EchoSavedTrackClip
import app.echo.android.model.library.EchoTrack
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext

internal const val CLIP_PREFIX = "ab:"

internal data class LocalMoment(val id: String, val track: EchoTrack, val label: String, val startMs: Long, val endMs: Long?)

internal fun clipMoment(clip: EchoSavedTrackClip, track: EchoTrack, term: String): LocalMoment? {
    if (track.id != clip.trackId || !track.source.isLocalAudioFile || !clip.isPlayable(track.durationMs)) return null
    if (listOf(clip.label, track.title, track.artist).none { it.contains(term.trim(), ignoreCase = true) }) return null
    return LocalMoment(CLIP_PREFIX + clip.id, track, clip.label, clip.startMs, clip.endMs)
}

/** Keep single-point Room bookmarks and saved A–B ranges separate, including their identities. */
internal class LocalMoments(
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val clips: SavedTrackClipStore,
) {
    suspend fun points(trackId: String, offset: Int) = withContext(Dispatchers.IO) {
        require(offset >= 0)
        repository.migrateLegacyBookmarkRanges()
        database.query(SimpleSQLiteQuery(
            """SELECT b.id,b.label,b.positionMs FROM library_bookmarks b
               JOIN visible_library_tracks t ON t.id=b.trackId WHERE b.trackId=?
               ORDER BY b.positionMs, b.id LIMIT 41 OFFSET ?""", arrayOf<Any>(trackId, offset)
        )).use { c ->
            buildList {
                while (c.moveToNext()) add(mapOf("id" to c.getString(0), "label" to c.getString(1), "positionMs" to c.getLong(2)))
            }
        }
    }

    suspend fun editPoint(trackId: String, position: Long, id: String?, expected: String?, label: String?) {
        repository.migrateLegacyBookmarkRanges()
        database.withTransaction {
            val dao = database.experienceDao()
            val old = dao.bookmarkAt(trackId, position)
            if (old?.id != id || old?.label != expected) throw LibraryFailure("bookmarkChanged", "Bookmark changed")
            if (label == null) {
                dao.deleteBookmark(requireNotNull(old).id)
            } else {
                val name = label.trim()
                require(name.length in 1..100)
                if (old == null) {
                    val song = database.trackDao().getTrackById(trackId)?.toEchoTrack()
                        ?: throw LibraryFailure("trackMissing", "Track unavailable")
                    require(song.source.isLocalAudioFile && position >= 0 &&
                        (song.durationMs <= 0 || position < song.durationMs))
                    dao.saveBookmark(LibraryBookmarkEntity("$trackId:$position", trackId, position, name))
                } else dao.saveBookmark(old.copy(label = name))
            }
        }
    }

    private suspend fun bookmarks(query: String, offset: Int, count: Int, id: String? = null) =
        repository.searchMoments(query, offset, count, id).map {
            LocalMoment(it.bookmark.id, it.track, it.bookmark.label, it.bookmark.positionMs, null)
        }

    private suspend fun ranges(query: String, id: String? = null): List<LocalMoment> {
        // SavedTrackClipStore caps this at 500. Resolve live track metadata in batches, not once per clip.
        val saved = clips.observe("").first().filter { id == null || CLIP_PREFIX + it.id == id }
        if (saved.isEmpty()) return emptyList()
        val ids = saved.map { it.trackId }.distinct()
        val hidden = repository.hiddenTrackIds(ids)
        val tracks = ids.filterNot(hidden::contains).chunked(256).flatMap {
            database.trackDao().getTracksByIds(it)
        }.associate { it.id to it.toEchoTrack() }
        return saved.mapNotNull { clip -> tracks[clip.trackId]?.let { clipMoment(clip, it, query) } }
    }

    suspend fun search(query: String, offset: Int, count: Int) = withContext(Dispatchers.IO) {
        val limit = if (count > 0) count.coerceAtMost(101) else 30
        repository.migrateLegacyBookmarkRanges()
        val ranges = ranges(query)
        val start = offset.coerceAtLeast(0)
        val page = ranges.drop(start).take(limit)
        val points = if (page.size == limit) emptyList() else
            bookmarks(query, (start - ranges.size).coerceAtLeast(0), limit - page.size)
        (page + points).map {
            mapOf("id" to it.id, "title" to it.label, "artist" to it.track.artist,
                "track" to it.track.title, "position" to it.startMs, "endMs" to it.endMs)
        }
    }

    suspend fun resolve(query: String, id: String): LocalMoment = withContext(Dispatchers.IO) {
        val matches = if (id.startsWith(CLIP_PREFIX)) ranges(query, id) else bookmarks(query, 0, 1, id)
        matches.firstOrNull { it.id == id } ?: throw LibraryFailure("trackMissing", "Saved moment is unavailable")
    }
}
