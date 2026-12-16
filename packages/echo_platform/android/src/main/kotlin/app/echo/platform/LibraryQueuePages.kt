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
        val browse = source["browse"] as? Map<String, Any?>
        if (browse != null) {
            val after = LibrarySongQueuePage.Cursor(lastId, cursor)
            val page = library.nextSongPage(source["query"] as? String ?: "", localBrowseOptions(browse), after)
            val tracks = library.tools.versions.resolvePreferredTrackVersions(page.tracks) { false }
            return page(tracks, page.next?.nextOffset, page.next?.lastTrackId)
        }
        val result = library.collections.call(MethodCall("collection", source + ("page" to cursor))) as Map<*, *>
        val ids = (result["entries"] as List<Map<String, Any?>>).map { it["id"] as String }
        val more = ids.isNotEmpty() && cursor * 50 < (result["total"] as Int)
        val resolved = library.queueTrackMap(ids)
        val queue = ids.mapNotNull { id -> resolved[id]?.let { id to it } }
        val next = if (more) LibraryQueuePages(library, source + ("cursor" to cursor + 1), ids.last()) else null
        // A concurrently deleted page must not strand a still-valid following page.
        if (queue.isEmpty() && next != null) return next.load()
        val sourceTrackIds = if (source["parentKind"] == "folder") queue.map { it.first } else null
        return withNext(queue.map { it.second }, next, sourceTrackIds)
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
