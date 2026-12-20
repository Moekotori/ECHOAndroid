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
