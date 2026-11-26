package app.echo.android.playback

import org.junit.Assert.assertEquals
import org.junit.Test

class EchoLibraryQueueContinuationTest {
    @Test
    fun trimOnlyRemovesPlayedLibraryEntriesAfterAppend() {
        val manualEntries = setOf(0, 2)
        assertEquals(listOf(1, 3, 4), playedLibraryEntriesToTrim(13, 8, 10) { it !in manualEntries })
        assertEquals(listOf(1), playedLibraryEntriesToTrim(13, 3, 10) { it !in manualEntries })
        assertEquals(emptyList<Int>(), playedLibraryEntriesToTrim(10, 8, 10) { true })
    }
}
