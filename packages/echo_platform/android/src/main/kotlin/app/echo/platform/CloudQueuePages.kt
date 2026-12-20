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
    return EchoTrackRef(
        id = cloudTrackId(id, key), uri = cloudMediaUri(id, key),
        title = (row["title"] as? String)?.ifEmpty { null } ?: row["name"] as? String ?: key, artist = row["artist"] as? String ?: "",
        album = row["album"] as? String, sourceId = "cloud",
        artworkUri = (row["coverKey"] as? String)?.takeIf { it.length in 1..4096 }
            ?.let { cloudArtworkUri(id, it) },
        durationMs = (row["durationMs"] as? Number)?.toLong()?.coerceAtLeast(0) ?: 0,
    ).toMediaItem().buildUpon().setMimeType(row["mime"] as? String).build()
}

/** Holds only the active listing's parameters, never a signed playback URL.
 * Provider page tokens are opaque and deliberately stay in the live session. */
@UnstableApi
internal class CloudQueuePages(
    private val cloud: MobileCloudLibrary,
    private val id: String,
    private val source: Map<String, Any?>,
) {
    private val view = requireNotNull(source["view"] as? String)
    private val query = source["query"] as? String ?: ""
    private val folder = source["folder"] as? String
    private val key = source["key"] as? String

    suspend fun load(): EchoLibraryQueuePage = withContext(Dispatchers.IO) {
        var cursor = requireNotNull(source["cursor"])
        val seen = mutableSetOf<Any>()
        while (seen.add(cursor)) {
            val page = read(cursor)
            if (view == "playlistTracks" && page["revision"] != source["revision"]) break
            val rows = (page["entries"] as List<*>).filterIsInstance<Map<*, *>>()
            // A server queue is already a snapshot. Keep the selected occurrence
            // and do not accidentally repeat the first 1,000 songs.
            val window = if (view == "queue") rows.drop(cursor as Int).take(100) else rows
            val items = window.filter { it["id"] != null }.map { cloudQueueItem(id, it) }
            val next = if (view == "queue") {
                ((cursor as Int) + window.size).takeIf { it < rows.size }
            } else page["next"]
            val following = next?.takeIf {
                it !in seen && (it !is Int || it > (cursor as Int)) && (it !is String || it.isNotEmpty())
            }
            if (items.isNotEmpty()) {
                val pages = following?.let { CloudQueuePages(cloud, id, source + ("cursor" to it)) }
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
