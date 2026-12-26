package app.echo.platform

import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.EchoLibraryQueuePage
import kotlin.random.Random

internal const val PlaylistSource = "playlist:"

internal data class PlaylistSong(val id: String, val member: Long?)

/** Freeze lightweight references, never decoded tracks. The checkpoint contains only the query,
 * order seed and list fingerprint. A changed list after process death must not splice into the queue. */
@UnstableApi
internal class PlaylistQueue(
    private val library: LocalLibrary,
    private val source: Map<String, Any?>,
    private val rows: List<PlaylistSong>,
) {
    val size get() = rows.size
    val origin get() = PlaylistSource + source.getValue("parentId")
    fun member(index: Int) = rows[index].member?.toString()
    fun checkpoint(offset: Int) = LibraryQueuePages(library, source + ("cursor" to offset), rows[offset - 1].id).checkpoint()

    suspend fun tracks(offset: Int, count: Int) =
        library.queueTracks(rows.subList(offset, offset + count).map { it.id })
            .also { if (it.size != count) throw LibraryFailure("playlistChanged", "Playlist tracks changed") }

    suspend fun page(offset: Int): EchoLibraryQueuePage {
        require(offset in rows.indices)
        val end = minOf(offset + 100, size)
        val more = end < size
        return EchoLibraryQueuePage(
            tracks(offset, end - offset),
            if (more) suspend { page(end) } else null,
            if (more) checkpoint(end) else null,
            if (rows[offset].member == null) null else rows.subList(offset, end).map { it.member.toString() },
        )
    }

    companion object {
        @Suppress("UNCHECKED_CAST")
        suspend fun open(library: LocalLibrary, source: Map<String, Any?>): PlaylistQueue {
            val ordered = library.collections.playlistSongs(requireNotNull(source["parentId"] as? String),
                source["query"] as? String ?: "", source["collectionBrowse"] as? Map<String, Any?>)
            if (ordered.isEmpty()) throw LibraryFailure("trackMissing", "Empty playlist")
            if (ordered.size > 10_000) throw LibraryFailure("playlistTooLarge", "Too many songs")
            val fingerprint = ordered.hashCode()
            if (source.containsKey("playlistSnapshot") && source["playlistSnapshot"] != fingerprint) {
                throw LibraryFailure("playlistChanged", "Playlist has changed")
            }
            val seed = source["shuffleSeed"] as? Int
            val rows = if (seed == null) ordered else ordered.shuffled(Random(seed))
            return PlaylistQueue(library, source + ("playlistSnapshot" to fingerprint), rows)
        }
    }
}
