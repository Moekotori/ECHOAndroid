package app.echo.android.data

import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.*
import org.junit.Test

class ApeTagReaderTest {
    @Test fun scanDecoratorPreservesApeTagsAndEmbeddedCue() {
        val cue = "FILE \"old.wav\" WAVE\nTRACK 01 AUDIO\nTITLE \"First\"\nINDEX 01 00:00:00\nTRACK 02 AUDIO\nTITLE \"Second\"\nINDEX 01 01:00:00"
        val items = item("Title", "Album image".toByteArray()) + item("CUESHEET", cue.toByteArray())
        val bytes = "wvpk".toByteArray() + ByteArray(72) + items + footer(items.size + 32, 2)
        assertEquals("Album image", readScanMetadata(randomInput(bytes), ::readLocalAudioTags)?.title)
        val sheet = readScanMetadata(randomInput(bytes), ApeTagReader::readCueChecked)!!
        assertEquals(listOf("First", "Second"), sheet.tracks.map { it.title })
        assertTrue(sheet.tracks.all { it.fileName == null })
        val source = app.echo.android.model.library.EchoTrack("saf:wv", "content://file/wv", "Image", "Artist", durationMs = 120_000).toLibraryTrackEntity()
        val expansion = source.resolveLocalCue(null, "album.wv") { sheet } as CueExpansion.Success
        assertEquals(listOf(60_000L, 60_000L), expansion.tracks.map { it.durationMs })
        assertNull(ApeTagReader.readCueChecked(randomInput("MAC ".toByteArray() + ByteArray(200))))
        val broken = items + footer(Int.MAX_VALUE, 2)
        assertThrows(java.io.IOException::class.java) { ApeTagReader.readCueChecked(randomInput(broken)) }
    }

    @Test fun apeTagsSurviveAnId3v1TrailerAndIncludeArtwork() {
        val image = byteArrayOf(1, 2, 3, 4)
        val items = item("Title", "歌曲".toByteArray()) + item("Artist", "歌手".toByteArray()) +
            item("Album Artist", "合辑歌手".toByteArray()) + item("Track", "2/12".toByteArray()) +
            item("Lyrics", "[00:01.00]歌词".toByteArray()) +
            item("Cover Art (Front)", "cover.png\u0000".toByteArray() + image, 2)
        val bytes = "MAC ".toByteArray() + ByteArray(72) + items + footer(items.size + 32, 6) +
            "TAG".toByteArray() + ByteArray(125)
        val input = randomInput(bytes)
        val tags = readLocalAudioTags(input)!!
        assertEquals("歌曲", tags.title)
        assertEquals("歌手", tags.artist)
        assertEquals("合辑歌手", tags.albumArtist)
        assertEquals(2, tags.trackNumber)
        assertEquals("[00:01.00]歌词", tags.lyrics)
        assertArrayEquals(image, tags.artworkBytes)
        assertEquals("image/png", tags.artworkMime)
    }

    @Test fun malformedTailAndUnseekableStreamsDoNotWalkTheAudio() {
        val bytes = "MAC ".toByteArray() + ByteArray(72) + footer(Int.MAX_VALUE, 1)
        assertNull(readLocalAudioTags(randomInput(bytes)))
        val input = bytes.inputStream()
        assertNull(ApeTagReader.read(input))
        assertEquals(bytes.size, input.available())
        val badItem = item("Title", "x".toByteArray()).also {
            ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).putInt(Int.MAX_VALUE)
        }
        assertNull(ApeTagReader.read(randomInput(badItem + footer(badItem.size + 32, 1))))
    }

    @Test fun fileStreamTailLookupRestoresTheCallerPosition() {
        val item = item("Title", "Disk title".toByteArray())
        val file = java.io.File.createTempFile("echo-ape-tags-", ".ape")
        try {
            file.writeBytes("MAC ".toByteArray() + ByteArray(72) + item + footer(item.size + 32, 1))
            file.inputStream().use { input ->
                input.skip(10)
                assertEquals("Disk title", ApeTagReader.read(input)?.title)
                assertEquals(10L, input.channel.position())
            }
        } finally { file.delete() }
    }

    @Test fun apeWithoutApeV2KeepsLegacyId3v1Metadata() {
        val trailer = ByteArray(128)
        "TAG".toByteArray().copyInto(trailer)
        "Legacy song".toByteArray().copyInto(trailer, 3)
        "Legacy artist".toByteArray().copyInto(trailer, 33)
        val tags = readLocalAudioTags(randomInput("MAC ".toByteArray() + ByteArray(72) + trailer))!!
        assertEquals("Legacy song", tags.title)
        assertEquals("Legacy artist", tags.artist)
    }

    @Test fun checksFileTailCapabilitySeparatelyFromAbsenceOfTags() {
        val audio = apeAudio()
        val tags = item("Title", "Song".toByteArray()) + item("Rating", "80".toByteArray()) +
            item("Disc", "1/2".toByteArray()) + item("TrackTotal", "12".toByteArray()) +
            item("REPLAYGAIN_ALBUM_GAIN", "-6.25 dB".toByteArray())
        val bytes = audio + tags + footer(tags.size + 32, 5)
        val seekable = inspectLocalAudioTags(randomInput(bytes))
        assertEquals("audio/ape", seekable.verifiedMimeType)
        assertEquals(16, seekable.ape?.bitDepth)
        assertEquals(2, seekable.ape?.channels)
        assertEquals(4, seekable.tags?.rating)
        assertEquals(12, seekable.tags?.trackTotal)
        assertEquals(2, seekable.tags?.discTotal)
        assertEquals(-6.25f, seekable.tags?.replayGainAlbumGainDb)
        assertFalse(seekable.tailReadFailed)
        val unseekable = readScanMetadata(bytes.inputStream(), ::inspectLocalAudioTags)
        assertEquals("audio/ape", unseekable.verifiedMimeType)
        assertNull(unseekable.tags)
        assertTrue(unseekable.tailReadFailed)
        val missing = inspectLocalAudioTags(randomInput(audio))
        assertNull(missing.tags)
        assertFalse(missing.tailReadFailed)
    }

    @Test fun rewriteUsesNativeApeTagsDespiteMpegMimeAndKeepsUnknownItems() {
        val audio = apeAudio()
        val extra = item("Custom Link", "https://example.invalid".toByteArray(), 4) +
            item("Track", "3/12".toByteArray()) + item("Rating", "80".toByteArray()) +
            item("Cover Art (Back)", byteArrayOf(0, 1, 2, 3), 2)
        val directory = kotlin.io.path.createTempDirectory("echo-ape-rewrite-").toFile()
        try {
            val source = directory.resolve("source.ape").apply { writeBytes(audio + extra + footer(extra.size + 32, 4)) }
            val dest = directory.resolve("tagged.ape")
            val fields = AudioTagFields("我們的愛", "F.I.R.", "Album", null, 4, null, 2004)
            assertEquals(AudioTagRewriteStatus.Written, AudioFileTagRewriter.rewriteFile(source, dest, fields, "audio/mpeg"))
            assertArrayEquals(audio, dest.readBytes().copyOf(audio.size))
            val block = dest.inputStream().use(::readApeTagBlock)
            assertArrayEquals(byteArrayOf(0, 1, 2, 3), block.items.single { it.key == "Cover Art (Back)" }.value)
            assertEquals(4, block.items.single { it.key == "Custom Link" }.flags)
            val tags = dest.inputStream().use(::readLocalAudioTags)
            assertTrue(tags.matchesWrittenTags(fields))
            assertEquals(12, tags?.trackTotal)
            assertEquals(4, tags?.rating)
            val legacy = java.io.ByteArrayOutputStream()
            val fakeMpeg = byteArrayOf(-1, -5, -112, 0, 1, 2, 3, 4, 5, 6)
            val legacyFields = fields.copy(album = "Old album")
            assertEquals(AudioTagRewriteStatus.Written,
                AudioFileTagRewriter.rewrite(fakeMpeg.inputStream(), legacy, legacyFields, "audio/mpeg"))
            source.writeBytes(legacy.toByteArray().dropLast(fakeMpeg.size).toByteArray() + audio)
            val cleared = fields.copy(album = null)
            assertEquals(AudioTagRewriteStatus.Written, AudioFileTagRewriter.rewriteFile(source, dest, cleared, "audio/mpeg"))
            val inspection = dest.inputStream().use(::inspectLocalAudioTags)
            assertEquals("audio/ape", inspection.verifiedMimeType)
            assertTrue(inspection.tags.matchesWrittenTags(cleared))
            val lastGood = dest.readBytes()
            source.writeBytes(audio + footer(Int.MAX_VALUE, 1))
            assertEquals(AudioTagRewriteStatus.InvalidSource, AudioFileTagRewriter.rewriteFile(source, dest, fields, "audio/mpeg"))
            assertArrayEquals(lastGood, dest.readBytes())
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun apeAudio(): ByteArray = ByteBuffer.allocate(180).order(ByteOrder.LITTLE_ENDIAN)
        .put("MAC ".toByteArray()).putShort(3990).putShort(0)
        .putInt(52).putInt(24).putInt(4).putInt(0).putInt(100).putInt(0).putInt(0).put(ByteArray(16))
        .putShort(2000).putShort(0).putInt(294_912).putInt(44_100).putInt(1)
        .putShort(16).putShort(2).putInt(44_100).putInt(80).put(ByteArray(100)).array()

    private fun randomInput(bytes: ByteArray) = RandomAccessTagInput(bytes.size.toLong()) { at, count ->
        bytes.copyOfRange(at.toInt(), at.toInt() + count)
    }
    private fun item(key: String, data: ByteArray, flags: Int = 0): ByteArray =
        ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(data.size).putInt(flags).array() +
            key.toByteArray() + 0 + data
    private fun footer(size: Int, count: Int): ByteArray = ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN)
        .put("APETAGEX".toByteArray()).putInt(2000).putInt(size).putInt(count).putInt(0).putLong(0).array()
}
