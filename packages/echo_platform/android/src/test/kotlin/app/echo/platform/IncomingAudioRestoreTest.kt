package app.echo.platform

import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.playback.EchoPlaybackSessionSnapshot
import app.echo.android.playback.withoutHiddenTracks
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class IncomingAudioRestoreTest {
    private val expired = track("incoming:expired", "content://provider/expired")
    private val retained = track("incoming:retained", "content://provider/durable")
    private val indexed = track("indexed", "content://media/external/1")

    @Test fun probeOnlyIncomingItemsAndKeepReadableDuplicateOccurrences() = runBlocking {
        val queue = snapshot(listOf(expired, retained, expired, indexed, retained), index = 4)
        val probed = mutableListOf<String>()
        val invalid = queue.unreadableIncomingIds(emptySet()) { uri ->
            probed += uri
            uri == retained.uri
        }

        assertEquals(listOf(expired.uri, retained.uri), probed)
        assertEquals(setOf(expired.id), invalid)
        val restored = checkNotNull(queue.withoutHiddenTracks(invalid))
        assertEquals(listOf(retained, indexed, retained), restored.queue)
        assertEquals(2, restored.currentIndex)
        assertEquals(5_000L, restored.positionMs)
        assertTrue(restored.playWhenReady)
        assertEquals(listOf(2, 1, 0), restored.shuffleOrder)
    }

    @Test fun expiredCurrentItemFallsBackPausedAndTheEmptyQueueStaysEmpty() = runBlocking {
        val queue = snapshot(listOf(indexed, expired, retained), index = 1)
        val invalid = queue.unreadableIncomingIds(emptySet()) { it != expired.uri }
        val restored = checkNotNull(queue.withoutHiddenTracks(invalid))
        assertEquals(retained, restored.queue[restored.currentIndex])
        assertEquals(0L, restored.positionMs)
        assertFalse(restored.playWhenReady)
        assertNull(snapshot(listOf(expired), index = 0).withoutHiddenTracks(invalid))
    }

    private fun track(id: String, uri: String) = EchoTrackRef(id = id, uri = uri, title = id, artist = "")

    private fun snapshot(tracks: List<EchoTrackRef>, index: Int) = EchoPlaybackSessionSnapshot(
        queue = tracks, currentIndex = index, positionMs = 5_000, playWhenReady = true,
        shuffleEnabled = true, shuffleOrder = tracks.indices.reversed().toList(),
    )
}
