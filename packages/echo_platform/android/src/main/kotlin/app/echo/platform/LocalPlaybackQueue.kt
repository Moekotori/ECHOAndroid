package app.echo.platform

import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.queueContext
import app.echo.android.playback.queueShuffleOrder
import io.flutter.plugin.common.MethodCall

/** Media3 owns the ordered occurrences. Flutter submits indices against a specific playlist revision. */
@UnstableApi
internal class LocalPlaybackQueue {
    var revision = 0L
        private set
    private var orderRevision = 0L
    private var lastTimeline: java.lang.ref.WeakReference<androidx.media3.common.Timeline>? = null

    // Timeline snapshots are immutable. A new engine timeline can change shuffle
    // order without a change to the controller's playlist or current item.
    fun shuffleRevision(engine: Player?): Long? {
        if (engine?.shuffleModeEnabled != true) return null
        val timeline = engine.currentTimeline
        if (timeline !== lastTimeline?.get()) {
            lastTimeline = java.lang.ref.WeakReference(timeline)
            orderRevision++
        }
        return orderRevision
    }

    fun changed() {
        revision++
    }

    // The controller preserves playlist indices but may omit ExoPlayer's custom shuffle order.
    // Only expose the traversal when both timelines still describe the same occurrences.
    private fun shuffleOrder(player: Player, engine: Player?): List<Int>? {
        if (!player.shuffleModeEnabled || engine?.shuffleModeEnabled != true ||
            player.mediaItemCount != engine.mediaItemCount ||
            player.currentMediaItemIndex != engine.currentMediaItemIndex) return null
        val order = engine.queueShuffleOrder()
        if (order.size != player.mediaItemCount) return null
        for (index in order) {
            val row = player.getMediaItemAt(index)
            val native = engine.getMediaItemAt(index)
            if (row.mediaId != native.mediaId || row.queueContext()?.entryId != native.queueContext()?.entryId) return null
        }
        return order
    }

    fun snapshot(player: Player, engine: Player? = null, knownRevision: Long? = null): Map<String, Any?> = mapOf(
        "revision" to revision,
        "shuffleRevision" to shuffleRevision(engine),
        "shuffleOrder" to shuffleOrder(player, engine),
        "items" to if (knownRevision == revision) null else List(player.mediaItemCount) { index ->
            val item = player.getMediaItemAt(index)
            val data = item.mediaMetadata
            mapOf(
                "id" to item.mediaId,
                "nextUp" to (item.queueContext()?.nextUp == true),
                "smartRadioReasons" to item.smartRadioReasons(),
                "entryId" to item.queueContext()?.entryId,
                "title" to data.title?.toString(),
                "artist" to data.artist?.toString(),
                "album" to data.albumTitle?.toString(),
                "durationMs" to (data.durationMs ?: 0L),
                "hasArtwork" to (data.artworkUri != null || localArtworkTrack(item.mediaId)),
            )
        },
    )

    /** Bounded preview for the player surface. The full timeline is read only by the queue sheet. */
    fun upcoming(player: Player, paging: Boolean = false): List<Map<String, String?>> {
        val count = player.mediaItemCount
        val current = player.currentMediaItemIndex
        if (current !in 0 until count || player.shuffleModeEnabled || player.repeatMode == Player.REPEAT_MODE_ONE) return emptyList()
        val remaining = if (!paging && player.repeatMode == Player.REPEAT_MODE_ALL) count - 1 else count - current - 1
        return List(minOf(8, remaining)) { offset ->
            val item = player.getMediaItemAt((current + offset + 1) % count)
            mapOf("id" to item.mediaId, "title" to item.mediaMetadata.title?.toString(), "artist" to item.mediaMetadata.artist?.toString())
        }
    }

    fun edit(player: Player, call: MethodCall, cancelContinuation: () -> Unit) {
        if (call.argument<Number>("revision")?.toLong() != revision) {
            throw LibraryFailure("queueChanged", "The playback queue has changed")
        }
        val count = player.mediaItemCount
        if (count == 0) return
        val current = player.currentMediaItemIndex.coerceIn(0, count - 1)
        fun index(key: String): Int = requireNotNull(call.argument<Int>(key)).also { require(it in 0 until count) }
        when (call.argument<String>("action")) {
            "play" -> {
                player.seekToDefaultPosition(index("index"))
                player.prepare()
                player.play()
            }
            "reshuffle" -> {
                if (!player.shuffleModeEnabled || count < 2) return
                // The service rebuilds its order on enable, respecting pending next-up items.
                player.shuffleModeEnabled = false
                player.shuffleModeEnabled = true
            }
            "move" -> {
                val from = index("index")
                val to = index("destination")
                fun pending(i: Int) = i != current && player.getMediaItemAt(i).queueContext()?.nextUp == true
                if ((0 until count).any(::pending)) {
                    // Pending requests must stay together immediately after the playing occurrence.
                    if (from == current || to == current || (from < current) != (to < current) ||
                        (minOf(from, to)..maxOf(from, to)).any { pending(it) != pending(from) }) {
                        throw LibraryFailure("queueChanged", "The pending playback section has changed")
                    }
                }
                player.moveMediaItem(from, to)
            }
            "remove" -> {
                val index = index("index")
                if (index != current) player.removeMediaItem(index)
            }
            "clear" -> {
                cancelContinuation()
                if (current + 1 < count) player.removeMediaItems(current + 1, count)
                if (current > 0) player.removeMediaItems(0, current)
            }
            else -> throw IllegalArgumentException("Unknown playback queue action")
        }
    }
}
