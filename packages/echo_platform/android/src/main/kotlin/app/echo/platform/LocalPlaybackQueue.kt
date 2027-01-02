package app.echo.platform

import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.queueContext
import io.flutter.plugin.common.MethodCall
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Media3 owns the ordered occurrences. Flutter submits indices against a specific playlist revision. */
@UnstableApi
internal class LocalPlaybackQueue {
    var revision = 0L
        private set
    private var orderRevision = 0L
    private var manualEntries: List<Int>? = null
    private var verifiedOrder: List<Int>? = null
    private var lastTimeline: java.lang.ref.WeakReference<Timeline>? = null

    // Timeline snapshots are immutable. A new engine timeline can change shuffle
    // order without a change to the controller's playlist or current item.
    fun shuffleRevision(engine: Player?): Long? {
        if (engine?.shuffleModeEnabled != true) return null
        val timeline = engine.currentTimeline
        if (timeline !== lastTimeline?.get()) {
            lastTimeline = java.lang.ref.WeakReference(timeline)
            verifiedOrder = null
            orderRevision++
        }
        return orderRevision
    }

    fun changed() {
        revision++
        manualEntries = null
        verifiedOrder = null
    }

    /** Physical ranges never traverse the shuffle order. The initial view may
     * move to the last page after a removal. Subsequent reads keep exact offsets. */
    suspend fun window(
        player: Player, offset: Int, limit: Int, expectedRevision: Long?, includeNextUp: Boolean,
    ): Map<String, Any?> {
        require(offset >= 0 && limit in 1..256)
        val start = if (expectedRevision == null) minOf(offset, (player.mediaItemCount - limit).coerceAtLeast(0))
            else offset
        return snapshot(player, offset = start, limit = limit,
            expectedRevision = expectedRevision ?: revision, includeNextUp = includeNextUp)
    }

    // MediaController can omit the custom shuffle order. Verify occurrence
    // identity against the engine while traversing its immutable timeline.
    private fun shuffleOrder(controller: Timeline, engine: Timeline): List<Int>? {
        val count = controller.windowCount
        val order = ArrayList<Int>(count)
        val row = Timeline.Window()
        val native = Timeline.Window()
        var index = engine.getFirstWindowIndex(true)
        while (index != C.INDEX_UNSET && order.size < count) {
            if (index !in 0 until count) return null
            if (controller !== engine) {
                val a = controller.getWindow(index, row).mediaItem
                val b = engine.getWindow(index, native).mediaItem
                if (a.mediaId != b.mediaId || a.queueContext()?.entryId != b.queueContext()?.entryId) return null
            }
            order.add(index)
            index = engine.getNextWindowIndex(index, Player.REPEAT_MODE_OFF, true)
        }
        return order.takeIf { it.size == count && index == C.INDEX_UNSET }
    }

    // Two manual occurrences suffice to tell whether any is not current.
    private fun nextUpIndices(timeline: Timeline): List<Int> = buildList {
        val window = Timeline.Window()
        for (i in 0 until timeline.windowCount) {
            if (timeline.getWindow(i, window).mediaItem.queueContext()?.nextUp == true) {
                add(i)
                if (size == 2) break
            }
        }
    }

    private fun requireRevision(expected: Long) {
        if (revision != expected) throw LibraryFailure("queueChanged", "The playback queue has changed")
    }

    private suspend fun verifiedShuffle(
        player: Player, engine: Player, timeline: Timeline, version: Long,
    ): Pair<Long?, List<Int>?> {
        // ExoPlayer can replace the provisional timeline once the playlist
        // reaches its playback thread. Retry the ordering only, never the edit.
        repeat(2) {
            val generation = shuffleRevision(engine)
            if (generation == null || !player.shuffleModeEnabled ||
                timeline.windowCount != engine.mediaItemCount ||
                player.currentMediaItemIndex != engine.currentMediaItemIndex
            ) return generation to null
            verifiedOrder?.let { return generation to it }
            val native = engine.currentTimeline
            val order = withContext(Dispatchers.Default) { shuffleOrder(timeline, native) }
            requireRevision(version)
            if (generation == shuffleRevision(engine)) {
                verifiedOrder = order
                return generation to order
            }
        }
        return shuffleRevision(engine) to null
    }

    suspend fun snapshot(
        player: Player, engine: Player? = null, knownRevision: Long? = null,
        offset: Int = 0, limit: Int? = null, expectedRevision: Long? = null,
        includeNextUp: Boolean = false,
    ): Map<String, Any?> {
        // Player access stays on its application thread. Never hold the
        // playback command lock while mapping a page or walking an order.
        val version = revision
        val timeline = player.currentTimeline
        val total = timeline.windowCount
        if (offset !in 0..total || (offset > 0 || expectedRevision != null) && expectedRevision != version) {
            throw LibraryFailure("queueChanged", "The playback queue has changed")
        }
        val length = minOf(total - offset, limit?.coerceIn(1, 256) ?: total)
        val checkManual = includeNextUp && total > length
        val existing = manualEntries
        val (rows, manual) = withContext(Dispatchers.Default) {
            val window = Timeline.Window()
            val rows = if (knownRevision == version) null else List(length) { relative ->
                val item = timeline.getWindow(offset + relative, window).mediaItem
                val data = item.mediaMetadata
                val context = item.queueContext()
                mapOf(
                    "id" to item.mediaId,
                    "nextUp" to (context?.nextUp == true),
                    "smartRadioReasons" to if (context?.source == null) emptyList() else item.smartRadioReasons(),
                    "entryId" to context?.entryId,
                    "title" to data.title?.toString(),
                    "artist" to data.artist?.toString(),
                    "album" to data.albumTitle?.toString(),
                    "durationMs" to (data.durationMs ?: 0L),
                    "hasArtwork" to (data.artworkUri != null || localArtworkTrack(item.mediaId)),
                )
            }
            val manual = if (checkManual) existing ?: nextUpIndices(timeline) else null
            rows to manual
        }
        requireRevision(version)
        val (shuffleVersion, order) = if (offset == 0 && engine != null) {
            verifiedShuffle(player, engine, timeline, version)
        } else null to null
        if (manual != null) manualEntries = manual
        return mapOf(
            "revision" to version, "offset" to offset, "total" to total,
            "shuffleRevision" to shuffleVersion, "shuffleOrder" to order,
            "nextUpIndices" to manual, "items" to rows,
        )
    }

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

    suspend fun edit(
        player: Player, call: MethodCall,
        removeEntry: suspend (String, String) -> Unit,
        cancelContinuation: () -> Unit,
    ) {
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
                val hasPending = manualEntries?.any { it != current } ?: (0 until count).any(::pending)
                if (hasPending) {
                    // Pending requests must stay together immediately after the playing occurrence.
                    val fromPending = pending(from)
                    if (from == current || to == current || (from < current) != (to < current) ||
                        (minOf(from, to)..maxOf(from, to)).any { pending(it) != fromPending }) {
                        throw LibraryFailure("queueChanged", "The pending playback section has changed")
                    }
                }
                player.moveMediaItem(from, to)
            }
            "remove" -> {
                val index = index("index")
                if (index == current) return
                val entry = player.getMediaItemAt(index).queueContext()?.entryId
                val active = player.currentMediaItem?.queueContext()?.entryId
                if (player.shuffleModeEnabled && entry != null && active != null) {
                    removeEntry(entry, active)
                } else player.removeMediaItem(index)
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
