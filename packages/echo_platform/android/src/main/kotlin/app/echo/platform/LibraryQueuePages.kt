package app.echo.platform

import androidx.media3.common.util.UnstableApi
import app.echo.android.data.LibrarySongQueuePage
import app.echo.android.model.library.EchoTrack
import app.echo.android.playback.EchoLibraryQueuePage
import io.flutter.plugin.common.MethodCall
import org.json.JSONArray
import org.json.JSONObject

/** Saved together with the queue so a restored service can reopen the same Room query. */
@UnstableApi
internal class LibraryQueuePages(
    private val library: LocalLibrary,
    private val source: Map<String, Any?>,
    private val lastId: String,
) {
    fun checkpoint(): String = JSONObject().put("source", JSONObject(source)).put("lastId", lastId).toString()

    @Suppress("UNCHECKED_CAST")
    suspend fun load(): EchoLibraryQueuePage {
        val cursor = requireNotNull(source["cursor"] as? Int)
        if (source.containsKey("playlistSnapshot")) {
            return try {
                PlaylistQueue.open(library, source).page(cursor)
            } catch (_: LibraryFailure) {
                withNext(emptyList(), null)
            }
        }
        val browse = source["browse"] as? Map<String, Any?>
        if (browse != null) {
            val after = LibrarySongQueuePage.Cursor(lastId, cursor)
            val page = library.nextSongPage(source["query"] as? String ?: "", localBrowseOptions(browse), after)
            val tracks = library.tools.versions.resolvePreferredTrackVersions(page.tracks) { false }
            return page(tracks, page.next?.nextOffset, page.next?.lastTrackId)
        }
        var offset = cursor
        val query = source["query"] as? String ?: ""
        // Search ranking is different from the alphabetical library browser.
        // Use the same query as the rows, including the lyric index.
        while (true) {
            var memberKeys: List<String>? = null
            val (ids, following) = when (source["search"]) {
                "albumTracks" -> {
                    val rows = library.albums.trackWindow(requireNotNull(source["parentId"] as? String), offset, 101)
                    rows.take(100).map { it.id } to (offset + 100).takeIf { rows.size > 100 }
                }
                "tracks" -> {
                    val rows = library.searchTracks(query, offset, 50)
                    (rows["tracks"] as List<Map<String, Any?>>).map { it["id"] as String } to
                        (rows["nextOffset"] as? Number)?.toInt()
                }
                "lyrics" -> {
                    val rows = library.lyricSearch.search(query, offset, 50)
                    (rows["rows"] as List<Map<String, Any?>>).map { (it["track"] as Map<*, *>)["id"] as String } to
                        (rows["next"] as? Int)
                }
                else -> {
                    val result = library.collections.call(MethodCall("collection", source + ("page" to offset))) as Map<*, *>
                    val entries = result["entries"] as List<Map<String, Any?>>
                    val revision = (source["playlistRevision"] as? Number)?.toLong()
                    if (revision != null && entries.any { (it["playlistRevision"] as? Number)?.toLong() != revision }) {
                        return withNext(emptyList(), null)
                    }
                    val skip = if (offset == cursor) source["skip"] as? Int ?: 0 else 0
                    val page = entries.drop(skip)
                    if (revision != null) memberKeys = page.map { it.getValue("memberId").toString() }
                    val ids = page.map { it["id"] as String }
                    ids to (offset + 1).takeIf { entries.isNotEmpty() && offset * 50 < (result["total"] as Int) }
                }
            }
            val next = following?.takeIf { it > offset }
            val resolved = library.queueTrackMap(ids)
            val queue = ids.mapIndexedNotNull { index, id -> resolved[id]?.let { (memberKeys?.get(index) ?: id) to it } }
                .let { if (source["shufflePages"] == true) it.shuffled() else it }
            if (queue.isNotEmpty() || next == null) {
                val pages = next?.let { LibraryQueuePages(library, source - "skip" + ("cursor" to it), ids.last()) }
                val sourceTrackIds = if (source["parentKind"] == "folder" || memberKeys != null) queue.map { it.first } else null
                return withNext(queue.map { it.second }, pages, sourceTrackIds)
            }
            // A concurrently deleted page must not strand a valid following page.
            offset = next
        }
    }

    private fun page(tracks: List<EchoTrack>, offset: Int?, id: String?): EchoLibraryQueuePage {
        val next = if (offset != null && id != null) LibraryQueuePages(library, source + ("cursor" to offset), id) else null
        return withNext(tracks, next)
    }

    private fun withNext(tracks: List<EchoTrack>, next: LibraryQueuePages?, sourceTrackIds: List<String>? = null) =
        EchoLibraryQueuePage(tracks, next?.let { it::load }, next?.checkpoint(), sourceTrackIds)

    companion object {
        fun restore(library: LocalLibrary, checkpoint: String): LibraryQueuePages? = runCatching {
            val saved = JSONObject(checkpoint)
            val source = saved.getJSONObject("source").asMap()
            require(source["cursor"] is Int)
            LibraryQueuePages(library, source, saved.getString("lastId"))
        }.getOrNull()

        private fun JSONObject.asMap(): Map<String, Any?> = keys().asSequence().associateWith { key ->
            when (val value = get(key)) {
                is JSONObject -> value.asMap()
                is JSONArray -> (0 until value.length()).map(value::get)
                JSONObject.NULL -> null
                else -> value
            }
        }
    }
}
