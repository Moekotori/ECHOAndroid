package app.echo.platform.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WidgetRefreshTest {
    private val playing = EchoWidgetModel(idle = false, playing = true, observedAt = 1000L)
    private val lyrics = EchoWidgetLyricState.Lines(null, "A", "B", nextAtMs = 6000L)

    @Test fun staticWidgetsOnlyWakeForArtworkRetries() {
        val static = setOf(EchoWidgetKind.Cover, EchoWidgetKind.Control)
        assertNull(playing.nextWidgetRefresh(static, lyrics, 1000L, null))
        assertEquals(500L, playing.nextWidgetRefresh(static, lyrics, 1000L, 1500L))
        assertNull(playing.nextWidgetRefresh(setOf(EchoWidgetKind.Lyrics), lyrics.copy(nextAtMs = null), 1000L, null))
    }

    @Test fun earliestVisibleChangeWinsAtTheCurrentPlaybackRate() {
        val standard = setOf(EchoWidgetKind.Standard)
        assertEquals(15_000L, playing.nextWidgetRefresh(standard, lyrics, 1000L, null))
        val fast = playing.copy(playbackRate = 2.0)
        assertEquals(1_000L, fast.nextWidgetRefresh(standard, lyrics, 1000L, null))
        assertEquals(560L, fast.nextWidgetRefresh(standard + EchoWidgetKind.Lyrics, lyrics, 3500L, null))
    }
}
