package app.echo.platform

import app.echo.android.playback.EchoPlaybackListen
import app.echo.android.playback.EchoPlaybackSurfaceSnapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ListeningProgressTest {
    private val song = EchoPlaybackSurfaceSnapshot(
        mediaId = "a", positionMs = 59800, isPlaying = true, durationMs = 60000,
        listen = EchoPlaybackListen(5, 57800, 100),
    )

    @Test
    fun adjacentRepeatsFinishEachOccurrenceSeparately() {
        val next = song.copy(positionMs = 30, listen = EchoPlaybackListen(6, 30, 158),
            finishedListen = EchoPlaybackListen(5, 58000, 100))
        val end = song.listenProgress(next, 57800, 230)
        assertTrue(end.changed)
        assertEquals(58000L, end.heard)
        val following = next.copy(listen = EchoPlaybackListen(6, 1000, 158))
        val restart = next.listenProgress(following, 0, 970)
        assertFalse(restart.changed)
        assertEquals(1000L, restart.heard)
    }

    @Test
    fun seekOrLoopDoesNotConsumeThePreviousFinishedOccurrence() {
        val sought = song.copy(positionMs = 5, listen = EchoPlaybackListen(5, 58000, 100),
            finishedListen = EchoPlaybackListen(4, 99000, 1))
        val progress = song.listenProgress(sought, 57800, 200)
        assertFalse(progress.changed)
        assertEquals(58000L, progress.heard)
    }
}
