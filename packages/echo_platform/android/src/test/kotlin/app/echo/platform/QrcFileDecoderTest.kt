package app.echo.platform

import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.lyrics.EchoLyricsTextDecoder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class QrcFileDecoderTest {
    // Synthetic lyric encrypted and checked with the desktop reference implementation.
    private val hex = "ee7befb746f93831d42dcdf2e21f0d5dd9fd95a45509a6454e1d4966f9a90d46de" +
        "ef2d2df216c6a294427c297b494834eb24dac4bae214477c407fa5aaaf324ae8bf4e501e4930e225ffc653e67efd42"
    private val file = ("9825b0ace3028368e8fc6c8ce4b4be463a66a4f7b2dee39cc79f62656d2ed05bcae131738de359a871f957" +
        "5a70f3b8efd500ab41dd864f8291b8c34bb47b124921e791ddd0df525a77cb2c12209b59d88a2d77fb60424212a6ac7d")
        .hexToByteArray()

    @Test fun encryptedFilesPreserveWordTiming() {
        for (input in listOf(file, "\uFEFF${hex.uppercase()}\r\n".toByteArray())) {
            val unpacked = QrcFileDecoder.unpack(input, "Song.QRC", 4096)
            val parsed = EchoLyricsParser.parse(requireNotNull(EchoLyricsTextDecoder.decode(unpacked)), "Song.QRC")
            val line = parsed.lines.single()
            assertEquals("晚安", line.text)
            assertEquals(listOf(1000L, 1300L), line.words.map { it.startMs })
            assertEquals(listOf(1300L, 1900L), line.words.map { it.endMs })
        }
    }

    @Test fun plainFilesPassThrough() {
        val plain = "[1000,900]晚(1000,300)安(1300,600)".toByteArray()
        assertSame(plain, QrcFileDecoder.unpack(plain, "Song.qrc", 4096))
        val hexText = hex.toByteArray()
        assertSame(hexText, QrcFileDecoder.unpack(hexText, "Song.txt", 4096))
    }

    @Test(expected = IllegalArgumentException::class)
    fun truncatedBinaryIsRejected() {
        QrcFileDecoder.unpack(file.copyOf(file.size - 1), "Song.qrc", 4096)
    }

    @Test(expected = IllegalArgumentException::class)
    fun decompressedFileRespectsLimit() {
        QrcFileDecoder.unpack(file, "Song.qrc", 16)
    }
}
