package app.echo.platform

import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.asQueueEntry
import app.echo.android.playback.queueContext
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/** Transfer ordered pages to Media3 without serializing a large album through Flutter. */
@UnstableApi
internal suspend fun enqueueAlbumPages(
    player: Player,
    total: Int,
    idle: Boolean,
    next: Boolean,
    connected: () -> Boolean,
    load: suspend (offset: Int, count: Int) -> List<MediaItem>,
) {
    if (total <= 0) throw LibraryFailure("trackMissing", "Album is empty")
    val insert = next && !idle
    val anchor = player.currentMediaItem?.queueContext()?.entryId
    var offset = 0
    while (offset < total) {
        currentCoroutineContext().ensureActive()
        val count = minOf(100, total - offset)
        val items = load(offset, count).map {
            if (!insert && it.queueContext() != null) it else it.asQueueEntry(nextUp = insert)
        }
        if (items.size != count) throw LibraryFailure("trackMissing", "Album changed")
        check(connected())
        when {
            idle && offset == 0 -> {
                player.setMediaItems(items, 0, 0)
                player.prepare()
            }
            insert -> {
                if (player.currentMediaItem?.queueContext()?.entryId != anchor) {
                    throw LibraryFailure("queueChanged", "Current song changed")
                }
                player.addMediaItems(player.currentMediaItemIndex + 1 + offset, items)
            }
            else -> player.addMediaItems(items)
        }
        offset += count
    }
}
