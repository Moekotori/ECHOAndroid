package app.echo.android.data

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

internal fun isApeTagSource(header: ByteArray, input: InputStream): Boolean {
    if (header.size < 4) return false
    if (header.decodeToString(0, 4) == "MAC ") return true
    if (header.size != 10 || header.decodeToString(0, 3) != "ID3") return false
    val size = header.tagSyncSafe(6) ?: return false
    val footer = if (header[3].toInt() == 4 && header[5].toInt() and 16 != 0) 10 else 0
    return size <= 16 * 1024 * 1024 && input.skipTagBytes(size.toLong() + footer) &&
        input.tagBytes(4)?.decodeToString() == "MAC "
}

internal object ApeTagRewriter {
    fun rewrite(source: File, destination: File, fields: AudioTagFields): AudioTagRewriteStatus {
        return source.inputStream().use { input ->
            val header = EchoApeMetadata.read(input) ?: return AudioTagRewriteStatus.InvalidSource
            val block = try { readApeTagBlock(input) } catch (_: IOException) {
                return AudioTagRewriteStatus.InvalidSource
            }
            if (block.version != 2000) return AudioTagRewriteStatus.UnsupportedFormat
            val bodyLength = source.length() - block.length - (block.legacy?.size ?: 0)
            if (bodyLength < (header.minimumFileLength ?: input.channel.position())) return AudioTagRewriteStatus.InvalidSource
            val items = updateItems(block.items, fields) ?: return AudioTagRewriteStatus.InvalidSource
            val length = items.sumOf { 9L + it.key.toByteArray().size + it.value.size } + 32
            if (length > ApeTagSizeLimit || items.size > ApeTagItemLimit) return AudioTagRewriteStatus.InvalidSource
            input.channel.position(0)
            val leadingId3 = try { AudioFileTagRewriter.updatedLeadingApeId3(input, fields) } catch (_: IOException) {
                return AudioTagRewriteStatus.InvalidSource
            }
            if (leadingId3 == null) input.channel.position(0)
            val bytesToCopy = bodyLength - input.channel.position()
            if (bytesToCopy <= 0) return AudioTagRewriteStatus.InvalidSource
            destination.outputStream().buffered().use { output ->
                leadingId3?.let(output::write)
                if (TagSliceInput(input, bytesToCopy).copyTo(output) != bytesToCopy) return AudioTagRewriteStatus.InvalidSource
                for (item in items) {
                    output.write(le(item.value.size, item.flags))
                    output.write(item.key.toByteArray())
                    output.write(0)
                    output.write(item.value)
                }
                output.write("APETAGEX".toByteArray())
                // APEv2 footer only. The size includes the footer itself.
                output.write(le(2000, length.toInt(), items.size, 0, 0, 0))
                block.legacy?.let { copyMp3WithUpdatedLegacyTags(it.inputStream(), output, fields) }
            }
            AudioTagRewriteStatus.Written
        }
    }

    private fun updateItems(original: List<ApeTagItem>, fields: AudioTagFields): List<ApeTagItem>? {
        val items = original.toMutableList()
        var protected = false
        fun replace(keys: List<String>, replacement: ApeTagItem?) {
            fun matches(item: ApeTagItem) = keys.any { it.equals(item.key, true) }
            val first = items.indexOfFirst(::matches)
            if (first >= 0 && items.any { matches(it) && it.flags and 1 != 0 }) {
                protected = true
                return
            }
            items.removeAll(::matches)
            if (replacement != null) items.add(if (first < 0) items.size else first, replacement)
        }
        fun text(keys: List<String>, value: String?) {
            val current = keys.firstNotNullOfOrNull { key ->
                items.firstOrNull { it.key.equals(key, true) }?.text()?.trim()?.takeIf(String::isNotEmpty)
            }
            if (current?.replace(0.toChar(), ';') == value || (current == null && value.isNullOrBlank())) return
            val encoded = value?.takeIf(String::isNotBlank)?.replaceNamesForApe(keys.first())
            replace(keys, encoded?.let { ApeTagItem(keys.first(), 0, it.toByteArray()) })
        }
        fun number(keys: List<String>, value: Int?) {
            val current = keys.firstNotNullOfOrNull { key -> items.firstOrNull { it.key.equals(key, true) }?.text() }
            if (current?.substringBefore('/')?.trim()?.toIntOrNull() == value) return
            val total = current?.substringAfter('/', "")?.trim()?.toIntOrNull()?.takeIf { it > 0 }
            text(keys, value?.let { if (total == null) it.toString() else "$it/$total" })
            if (value == null && total != null) {
                val totalKeys = if (keys.first() == "Track") listOf("TrackTotal", "TotalTracks") else listOf("DiscTotal", "TotalDiscs")
                if (items.none { item -> totalKeys.any { it.equals(item.key, true) } }) text(totalKeys, total.toString())
            }
        }
        text(listOf("Title"), fields.title)
        text(listOf("Artist"), fields.artist)
        text(listOf("Album"), fields.album)
        text(listOf("Album Artist", "AlbumArtist"), fields.albumArtist)
        number(listOf("Track", "TrackNumber"), fields.trackNumber)
        number(listOf("Disc", "DiscNumber"), fields.discNumber)
        val yearKeys = listOf("Year", "Date")
        val oldYear = yearKeys.firstNotNullOfOrNull { key -> items.firstOrNull { it.key.equals(key, true) }?.text() }
        if (oldYear?.take(4)?.toIntOrNull() != fields.year) text(yearKeys, fields.year?.toString())
        if (fields.genreModified || fields.genre != null) text(listOf("Genre"), fields.genre)
        if (fields.composerModified || fields.composer != null) text(listOf("Composer"), fields.composer)
        fields.lyrics?.let { text(listOf("Lyrics", "UnsyncedLyrics"), it) }
        fields.replayGainTrackGainDb?.let { text(listOf("REPLAYGAIN_TRACK_GAIN"), String.format(Locale.ROOT, "%+.2f dB", it)) }
        fields.artworkBytes?.let { bytes ->
            val ext = when (fields.artworkMime) {
                "image/png" -> "png"
                "image/webp" -> "webp"
                "image/gif" -> "gif"
                else -> "jpg"
            }
            val key = "Cover Art (Front)"
            replace(listOf(key), ApeTagItem(key, 2, "cover.$ext".toByteArray() + byteArrayOf(0) + bytes))
        }
        return items.takeUnless { protected }
    }

    private fun le(vararg values: Int): ByteArray =
        ByteBuffer.allocate(values.size * 4).order(ByteOrder.LITTLE_ENDIAN).apply { values.forEach { putInt(it) } }.array()
}

private fun String.replaceNamesForApe(key: String): String =
    if (key in listOf("Artist", "Album Artist", "Composer")) {
        LibraryArtistPolicy.names(this).joinToString(0.toChar().toString())
    } else this
