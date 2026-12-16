package app.echo.platform

import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.lyrics.LyricsClipPolicy
import app.echo.android.lyrics.LyricsSidecarDiscovery
import app.echo.android.lyrics.LyricsSidecarNames
import app.echo.android.model.lyrics.EchoLyricsFormat
import org.junit.Assert.assertEquals
import org.junit.Test

class WordTimedLyricsCompatibilityTest {
    @Test fun desktopExportMatchesSameNameAndKeepsCueWordTiming() {
        val path = "lyrics/Song.ECHO-LYRICS.JSON"
        val found = LyricsSidecarDiscovery.discover(
            LyricsSidecarNames.candidates("Song.flac", "Movement"),
            listOf(path),
        )
        assertEquals(path, found.single().primary)
        val parsed = EchoLyricsParser.parse(
            """{"schema":"echo.lyrics","version":1,"lines":[{"timeMs":2000,"endMs":3200,"text":"Hold on",
                "words":[{"startMs":2000,"endMs":2500,"text":"Hold"},{"startMs":2600,"endMs":3000,"text":"on"}]}]}""",
            path,
        )
        val line = requireNotNull(LyricsClipPolicy.sidecar(parsed, "Song.flac", 1000, 3100)).lines.single()
        assertEquals("Hold on", line.text)
        assertEquals(listOf(1000L, 1600L), line.words.map { it.startMs })
        assertEquals(listOf(1500L, 2000L), line.words.map { it.endMs })
    }

    @Test fun identifiesSquareWordTimestampsWithoutSplExtension() {
        val raw = "[00:01.0001]灯[00:01.4019]亮[00:02.0001]\nThe light is on"
        for (source in listOf(null, "Song.lrc", "Embedded")) {
            val parsed = EchoLyricsParser.parse(raw, source)
            assertEquals(EchoLyricsFormat.Spl, parsed.format)
            val line = parsed.lines.single()
            assertEquals("灯亮", line.text)
            assertEquals("The light is on", line.translation)
            assertEquals(listOf(1000L, 1401L), line.words.map { it.startMs })
        }
        val lrc = EchoLyricsParser.parse("[00:01.00][00:03.00]灯亮")
        assertEquals(EchoLyricsFormat.Lrc, lrc.format)
        assertEquals(2, lrc.lines.size)
    }
}
