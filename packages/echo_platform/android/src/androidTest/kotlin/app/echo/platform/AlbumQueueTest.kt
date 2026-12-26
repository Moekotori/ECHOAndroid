package app.echo.platform

import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.playback.asQueueEntry
import app.echo.android.playback.queueContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

@UnstableApi
class AlbumQueueTest {
    @Test fun pausedShuffleSnapshotsMatchTheActualNextOccurrenceAfterRemoval() = runBlocking(Dispatchers.Main.immediate) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val player = ExoPlayer.Builder(context).build()
        val queue = LocalPlaybackQueue()
        try {
            player.setMediaItems((0..30).map {
                MediaItem.Builder().setUri("file:///fixture/$it.wav").setMediaId("song${it % 5}").build().asQueueEntry()
            }, 18, 0L)
            player.repeatMode = androidx.media3.common.Player.REPEAT_MODE_ALL
            player.shuffleModeEnabled = true
            repeat(4) {
                val snapshot = queue.snapshot(player, player)
                val order = snapshot["shuffleOrder"] as List<*>
                val current = order.indexOf(player.currentMediaItemIndex)
                val next = order[(current + 1) % order.size] as Int
                assertEquals(player.nextMediaItemIndex, next)
                assertEquals(false, player.isPlaying)
                player.removeMediaItem(next)
                queue.changed()
            }
        } finally {
            player.release()
        }
    }

    @Test fun appendAndPlayNextIncludeTheLastPartialPage() = runBlocking(Dispatchers.Main.immediate) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val player = ExoPlayer.Builder(context).build()
        fun item(index: Int) = MediaItem.Builder().setUri("file:///fixture/$index.wav")
            .setMediaId(index.toString()).build()
        try {
            for (next in listOf(true, false)) {
                player.setMediaItems(listOf(item(-1).asQueueEntry(), item(-2).asQueueEntry()))
                enqueueAlbumPages(player, 1001, idle = false, next = next, connected = { true }) { offset, count ->
                    (offset until offset + count).map(::item)
                }
                val actual = (0 until player.mediaItemCount).map { player.getMediaItemAt(it).mediaId.toInt() }
                val album = (0..1000).toList()
                assertEquals(if (next) listOf(-1) + album + (-2) else listOf(-1, -2) + album, actual)
                assertEquals(next, player.getMediaItemAt(if (next) 1 else 2).queueContext()?.nextUp)
            }
        } finally {
            player.release()
        }
    }
}
