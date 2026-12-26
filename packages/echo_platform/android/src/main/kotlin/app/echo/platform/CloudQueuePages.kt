package app.echo.platform

import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.playback.EchoLibraryQueuePage
import app.echo.android.playback.toMediaItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@UnstableApi
internal fun cloudQueueItem(id: String, row: Map<*, *>): MediaItem {
    val key = requireNotNull(row["key"] as? String)
    require(key.length in 1..8192)
    val cue = CloudCueKey.parse(key)
    return EchoTrackRef(
        id = cloudTrackId(id, key), uri = cue?.uri(id) ?: cloudMediaUri(id, key),
        clipStartMs = cue?.startMs ?: 0L, clipEndMs = cue?.endMs ?: 0L, trackNumber = cue?.number,
        title = (row["title"] as? String)?.ifEmpty { null } ?: row["name"] as? String ?: key, artist = row["artist"] as? String ?: "",
        album = row["album"] as? String, sourceId = "cloud",
        artworkUri = (row["coverKey"] as? String)?.takeIf { it.length in 1..4096 }
            ?.let { cloudArtworkUri(id, it) },
        durationMs = (row["durationMs"] as? Number)?.toLong()?.coerceAtLeast(0) ?: 0,
    ).toMediaItem().buildUpon().setMimeType(row["mime"] as? String).build()
}

/** Cursor positions count occurrences, including repeated songs. Read only this slice of the snapshot. */
internal fun queueWindow(page: Map<String, Any?>, revision: String?, offset: Int): Pair<List<Map<*, *>>, Int?>? {
    if (revision.isNullOrEmpty() || revision != page["revision"]) return null
    val rows = page["entries"] as List<*>
    if (offset !in rows.indices) return null
    val end = minOf(offset + 100, rows.size)
    return rows.subList(offset, end).map { it as Map<*, *> } to end.takeIf { it < rows.size }
}

/** Holds only the active listing's parameters, never a signed playback URL.
 * Provider page tokens are opaque and deliberately stay in the live session. */
@UnstableApi
internal class CloudQueuePages(
    private val cloud: MobileCloudLibrary,
    private val id: String,
    private val source: Map<String, Any?>,
    private val snapshot: Map<String, Any?>? = if (source["view"] == "queue")
        cloud.queueSnapshot(id, source["revision"] as? String) else null,
) {
    private val view = requireNotNull(source["view"] as? String)
    private val query = source["query"] as? String ?: ""
    private val folder = source["folder"] as? String
    private val key = source["key"] as? String

    suspend fun load(): EchoLibraryQueuePage = withContext(Dispatchers.IO) {
        var cursor = requireNotNull(source["cursor"])
        val seen = mutableSetOf<Any>()
        while (seen.add(cursor)) {
            val page = snapshot ?: read(cursor)
            if (view == "playlistTracks" && page["revision"] != source["revision"]) break
            val (window, next) = if (view == "queue") {
                queueWindow(page, source["revision"] as? String, cursor as Int) ?: break
            } else {
                (page["entries"] as List<*>).filterIsInstance<Map<*, *>>() to page["next"]
            }
            val items = window.filter { it["id"] != null }.map { cloudQueueItem(id, it) }
            val following = next?.takeIf {
                it !in seen && (it !is Int || it > (cursor as Int)) && (it !is String || it.isNotEmpty())
            }
            if (items.isNotEmpty()) {
                val pages = following?.let { CloudQueuePages(cloud, id, source + ("cursor" to it), page.takeIf { view == "queue" }) }
                return@withContext EchoLibraryQueuePage(emptyList(), pages?.let { it::load }, mediaItems = items)
            }
            // A directory may have pages consisting entirely of subfolders.
            cursor = following ?: break
        }
        EchoLibraryQueuePage(emptyList(), null)
    }

    private suspend fun read(cursor: Any): Map<String, Any?> = when (view) {
        "directory" -> cloud.browse(id, folder, cursor as String).toChannel(id)
        "index" -> cloud.indexedTracks(id, query, cursor.toString().toInt())
        "offline", "offlineGroup" -> cloud.offlinePage(id, cursor as Int, key, 60, query)
        "queue", "bookmarks" -> cloud.navidrome(id).account(id, view, cursor as Int)
        else -> cloud.navidrome(id).page(id, view, key, folder, query, cursor as Int,
            source["sort"] as? String ?: "alphabeticalByName")
    }
}
