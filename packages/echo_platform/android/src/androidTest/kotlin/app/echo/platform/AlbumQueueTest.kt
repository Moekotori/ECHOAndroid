package app.echo.platform

import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.playback.asQueueEntry
import app.echo.android.playback.queueContext
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

@UnstableApi
class AlbumQueueTest {
    @Test fun shuffleChecksOccurrencesAndDropsStaleWorkerResults() = runBlocking(Dispatchers.Main.immediate) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val controller = ExoPlayer.Builder(context).build()
        val engine = ExoPlayer.Builder(context).build()
        val queue = LocalPlaybackQueue()
        try {
            val tracks = List(310) { MediaItem.Builder().setUri("file:///fixture/same.wav")
                .setMediaId("repeat").build().asQueueEntry() }
            controller.setMediaItems(tracks, 4, 0L)
            engine.setMediaItems(tracks.reversed(), 4, 0L)
            controller.shuffleModeEnabled = true
            engine.shuffleModeEnabled = true
            assertEquals(null, queue.snapshot(controller, engine, limit = 128)["shuffleOrder"])
            engine.setMediaItems(tracks, 4, 0L)
            val order = queue.snapshot(controller, engine, limit = 128)["shuffleOrder"] as List<*>
            assertEquals(tracks.size, order.size)
            val again = queue.snapshot(controller, engine, knownRevision = 0L)
            assertEquals(null, again["items"])
            assertEquals(order, again["shuffleOrder"])
            val pending = async(start = CoroutineStart.UNDISPATCHED) {
                runCatching { queue.window(controller, 128, 128, 0L, includeNextUp = false) }
            }
            queue.changed()
            assertEquals("queueChanged", (pending.await().exceptionOrNull() as LibraryFailure).code)
        } finally {
            engine.release()
            controller.release()
        }
    }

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
                val queue = LocalPlaybackQueue()
                val visible = queue.window(player, 990, 128, null, includeNextUp = true)
                assertEquals(875, visible["offset"])
                assertEquals(128, (visible["items"] as List<*>).size)
                assertEquals(if (next) listOf(1, 2) else emptyList(), visible["nextUpIndices"])
                val handoff = queue.window(player, 990, 50, 0L, includeNextUp = false)
                assertEquals(990, handoff["offset"])
                assertEquals(13, (handoff["items"] as List<*>).size)
                val head = queue.snapshot(player, limit = 200)
                assertEquals(1003, head["total"])
                assertEquals(200, (head["items"] as List<*>).size)
                val tail = queue.snapshot(player, offset = 1000, limit = 200, expectedRevision = 0L)
                assertEquals(actual.takeLast(3), (tail["items"] as List<*>).map {
                    ((it as Map<*, *>)["id"] as String).toInt()
                })
                queue.changed()
                val error = runCatching {
                    queue.snapshot(player, offset = 200, limit = 200, expectedRevision = 0L)
                }.exceptionOrNull()
                assertEquals("queueChanged", (error as LibraryFailure).code)
                val stale = runCatching {
                    queue.window(player, 0, 50, 0L, includeNextUp = false)
                }.exceptionOrNull()
                assertEquals("queueChanged", (stale as LibraryFailure).code)
            }
        } finally {
            player.release()
        }
    }
}
