package app.echo.android.data

import app.echo.android.model.library.CueSheet
import app.echo.android.model.library.CueSheetPolicy
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.util.Locale

/** APEv2 lives at the tail. Never walk audio data on a non-seekable provider. */
internal object ApeTagReader {
    fun read(input: InputStream): AudioTagFields? = try { readChecked(input) } catch (_: IOException) { null }

    fun readChecked(input: InputStream): AudioTagFields? = fields(readApeTagBlock(input))

    fun readCueChecked(input: InputStream): CueSheet? {
        val values = readApeTagBlock(input).items.filter { it.kind == 0 && it.key.equals("cuesheet", true) }
        val text = values.map {
            if (it.value.size > CueSheetPolicy.MaxCueBytes) throw IOException("Oversized embedded APEv2 CUE")
            try {
                Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(it.value)).toString()
            } catch (error: CharacterCodingException) {
                throw IOException("Invalid embedded APEv2 CUE", error)
            }
        }.distinct()
        if (text.size > 1) throw IOException("Conflicting embedded APEv2 CUE")
        val cue = text.singleOrNull()?.takeIf { it.isNotBlank() } ?: return null
        val sheet = CueSheetParser.parseText(cue) ?: throw IOException("Invalid embedded APEv2 CUE")
        return sheet.copy(fileName = null, tracks = sheet.tracks.map { it.copy(fileName = null) })
    }

    private fun fields(block: ApeTagBlock): AudioTagFields? {
        val values = linkedMapOf<String, String>()
        for (item in block.items) item.text()?.let { value ->
            values.putIfAbsent(item.key.uppercase(Locale.ROOT), value.replace('\u0000', ';').trim())
        }
        fun text(vararg keys: String): String? = keys.firstNotNullOfOrNull { values[it]?.takeIf(String::isNotBlank) }
        fun positive(value: String?) = value?.trim()?.toIntOrNull()?.takeIf { it > 0 }
        fun gain(key: String) = text(key)?.substringBefore(' ')?.toFloatOrNull()?.takeIf(Float::isFinite)
        val track = text("TRACK", "TRACKNUMBER")
        val disc = text("DISC", "DISCNUMBER")
        val front = block.items.firstNotNullOfOrNull {
            if (it.kind != 1 || !it.key.equals("cover art (front)", true) || it.value.size > MaxEmbeddedArtworkBytes) null
            else {
                val start = it.value.indexOf(0) + 1
                if (start !in 1 until it.value.size) null else
                    it.value.copyOfRange(start, it.value.size) to it.value.decodeToString(0, start - 1)
            }
        }
        return AudioTagFields(
            title = text("TITLE").orEmpty(), artist = text("ARTIST").orEmpty(), album = text("ALBUM"),
            albumArtist = text("ALBUM ARTIST", "ALBUMARTIST"),
            trackNumber = positive(track?.substringBefore('/')), discNumber = positive(disc?.substringBefore('/')),
            trackTotal = positive(text("TRACKTOTAL", "TOTALTRACKS")) ?: positive(track?.substringAfter('/', "")),
            discTotal = positive(text("DISCTOTAL", "TOTALDISCS")) ?: positive(disc?.substringAfter('/', "")),
            year = text("YEAR", "DATE")?.take(4)?.let(::positive), genre = text("GENRE"), composer = text("COMPOSER"),
            lyrics = text("LYRICS", "UNSYNCEDLYRICS"),
            musicRelations = musicRelationTags(values.entries.map { it.key to it.value }),
            artworkBytes = front?.first, artworkMime = front?.let { (bytes, name) ->
                apeArtworkMime(bytes) ?: if (name.endsWith(".png", true)) "image/png" else "image/jpeg"
            },
            rating = AudioTagRating.fields(values),
            replayGainTrackGainDb = gain("REPLAYGAIN_TRACK_GAIN"), replayGainAlbumGainDb = gain("REPLAYGAIN_ALBUM_GAIN"),
        ).takeUnless(AudioTagFields::isBlank)
    }
}

private fun apeArtworkMime(bytes: ByteArray): String? = when {
    bytes.size >= 8 && bytes.copyOfRange(0, 8).contentEquals(byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)) -> "image/png"
    bytes.size >= 3 && bytes[0] == (-1).toByte() && bytes[1] == (-40).toByte() && bytes[2] == (-1).toByte() -> "image/jpeg"
    bytes.size >= 12 && bytes.decodeToString(0, 4) == "RIFF" && bytes.decodeToString(8, 12) == "WEBP" -> "image/webp"
    bytes.size >= 6 && bytes.decodeToString(0, 6) in setOf("GIF87a", "GIF89a") -> "image/gif"
    else -> null
}
