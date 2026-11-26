package app.echo.android.playback

import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.error.EchoErrorLog
import app.echo.android.model.error.EchoErrorSource
import app.echo.android.model.library.EchoTrack
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

data class EchoLibraryQueuePage(
    val tracks: List<EchoTrack>,
    val loadNext: (suspend () -> EchoLibraryQueuePage)?,
)

/** Keeps a bounded window of a sequential library queue in the current playback service. */
@UnstableApi
internal class EchoLibraryQueueContinuation(
    private val scope: CoroutineScope,
    private val registerTrack: (EchoTrack) -> Unit,
    private val retainTracks: (Set<String>) -> Unit,
) {
    private class Window(
        var tailEntry: String,
        val entries: MutableSet<String>,
        val source: String?,
        var loadNext: (suspend () -> EchoLibraryQueuePage)?,
        var attached: Boolean = false,
        var failedEntry: String? = null,
        var revision: Int = 0,
    )

    private var window: Window? = null
    private var loading: Job? = null

    fun replace(player: Player?, initial: List<MediaItem>, loadNext: (suspend () -> EchoLibraryQueuePage)?) {
        clear()
        if (loadNext == null) return
        val tail = initial.lastOrNull()?.queueContext() ?: return
        val entries = initial.mapNotNull { it.queueContext()?.entryId }.toMutableSet()
        window = Window(tail.entryId, entries, tail.source, loadNext)
        player?.let { onPlayerChanged(it, timelineChanged = true) }
    }

    fun clear() {
        window = null
        loading?.cancel()
        loading = null
    }

    fun onPlayerChanged(player: Player, timelineChanged: Boolean) {
        val active = window ?: return
        val load = active.loadNext ?: return
        if (timelineChanged || !active.attached) {
            if (!player.containsEntry(active.tailEntry)) {
                if (active.attached) clear()
                return
            }
            active.attached = true
        }
        if (!player.needsLibraryQueuePage()) {
            active.revision++
            return
        }
        if (loading?.isActive == true) return
        val entry = player.currentMediaItem?.queueContext()?.entryId ?: return
        if (entry == active.failedEntry) return
        val revision = active.revision
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                val page = load()
                val items = withContext(Dispatchers.Default) {
                    page.tracks.map { it.toMediaItem().asQueueEntry(source = active.source) }
                }
                if (window !== active || active.revision != revision || !player.needsLibraryQueuePage() ||
                    !player.containsEntry(active.tailEntry)) return@launch
                active.loadNext = page.loadNext
                if (items.isEmpty()) return@launch

                val previousCount = player.mediaItemCount
                val reachedEnd = player.playbackState == Player.STATE_ENDED
                page.tracks.forEach(registerTrack)
                active.tailEntry = checkNotNull(items.last().queueContext()).entryId
                items.mapNotNullTo(active.entries) { it.queueContext()?.entryId }
                player.addMediaItems(items)
                if (reachedEnd) {
                    player.seekTo(previousCount, 0L)
                    player.prepare()
                }
                trimPlayedEntries(player, active, protectCurrent = if (reachedEnd) previousCount else player.currentMediaItemIndex)
                retainTracks((0 until player.mediaItemCount).mapTo(HashSet()) { player.getMediaItemAt(it).mediaId })
                if (active.loadNext == null) window = null
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                active.failedEntry = entry
                EchoErrorLog.record(EchoErrorSource.Playback, "Could not extend the library queue", throwable = error)
            }
        }
        loading = job
        job.start()
        job.invokeOnCompletion {
            if (loading === job) {
                loading = null
                if (window === active && active.revision != revision) onPlayerChanged(player, timelineChanged = true)
            }
        }
    }

    private fun trimPlayedEntries(player: Player, active: Window, protectCurrent: Int) {
        val removals = playedLibraryEntriesToTrim(player.mediaItemCount, protectCurrent, MaxWindowSize) { index ->
            player.getMediaItemAt(index).queueContext()?.entryId in active.entries
        }
        val removed = removals.toHashSet()
        val live = HashSet<String>()
        for (index in 0 until player.mediaItemCount) {
            val entry = player.getMediaItemAt(index).queueContext()?.entryId ?: continue
            if (index !in removed && entry in active.entries) live += entry
        }
        active.entries.retainAll(live)
        var end = removals.size
        while (end > 0) {
            var start = end - 1
            while (start > 0 && removals[start - 1] + 1 == removals[start]) start--
            player.removeMediaItems(removals[start], removals[end - 1] + 1)
            end = start
        }
    }

    private fun Player.containsEntry(entry: String): Boolean =
        (mediaItemCount - 1 downTo 0).any { getMediaItemAt(it).queueContext()?.entryId == entry }

    private fun Player.canExtendLibraryQueue(): Boolean = !shuffleModeEnabled && repeatMode == Player.REPEAT_MODE_OFF

    private fun Player.needsLibraryQueuePage(): Boolean =
        canExtendLibraryQueue() && playWhenReady && currentMediaItemIndex >= 0 &&
            (playbackState != Player.STATE_IDLE || playerError != null) &&
            mediaItemCount - currentMediaItemIndex <= PrefetchCount

    private companion object {
        const val MaxWindowSize = 1_000
        const val PrefetchCount = 16
    }
}

internal fun playedLibraryEntriesToTrim(
    itemCount: Int,
    currentIndex: Int,
    maxWindowSize: Int,
    isLibraryEntry: (Int) -> Boolean,
): List<Int> {
    val excess = itemCount - maxWindowSize
    val playedCount = currentIndex.coerceIn(0, itemCount)
    if (excess <= 0 || playedCount == 0) return emptyList()
    val played = ArrayList<Int>(minOf(excess, playedCount))
    for (index in 0 until playedCount) {
        if (isLibraryEntry(index)) played += index
        if (played.size == excess) break
    }
    return played
}
