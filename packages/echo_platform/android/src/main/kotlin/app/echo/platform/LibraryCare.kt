package app.echo.platform

import android.graphics.BitmapFactory
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.lyrics.EchoLyricsJson
import app.echo.android.model.library.EchoTrackMetadataUpdate
import app.echo.android.model.lyrics.EchoLyrics
import java.security.MessageDigest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A scan reads only local sources. Large lyric documents cross the channel only
 * for a track the user has explicitly asked us to analyse. */
internal class LibraryCare(private val repository: EchoLibraryRepository, private val lyrics: LocalTrackLyrics) {
    suspend fun inspect(row: LibraryTrackEntity, preview: Boolean) = withContext(Dispatchers.IO) {
        val value = lyrics.resolvedForPlayback(row)
        val lead = value?.lines.orEmpty().filter { !it.isBackground && it.text.isNotBlank() }
        mapOf(
            "revision" to revision(row),
            "lyricsRevision" to if (preview) lyricRevision(row, value) else null,
            "edited" to (row.metadataEditedAtEpochMs != null),
            "protected" to lyrics.hasPersonalLyrics(row.id),
            "artwork" to !row.artworkUri.isNullOrBlank(),
            "lines" to lead.size,
            "timed" to lead.count { it.startMs >= 0L },
            "words" to lead.count { it.words.isNotEmpty() },
            "preview" to if (preview) value?.toChannel() else null,
        )
    }

    private fun revision(row: LibraryTrackEntity) = digest(row,
        row.fingerprint, row.title, row.artist, row.album, row.metadataEditedAtEpochMs, row.artworkUri)

    // A catalog-only change may be saved separately from the same review.
    // Recheck both the audio and the actual lyric source, not editable tags.
    private fun lyricRevision(row: LibraryTrackEntity, value: EchoLyrics?) =
        digest(row, "lyrics", value?.let { EchoLyricsJson.encode(it) })

    private fun digest(row: LibraryTrackEntity, vararg details: Any?): String {
        val digest = MessageDigest.getInstance("SHA-256")
        listOf(row.id, row.contentUri, row.dateModifiedSeconds, row.sizeBytes, row.durationMs, *details).forEach {
            digest.update(it.toString().toByteArray())
            digest.update(0.toByte())
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    suspend fun apply(row: LibraryTrackEntity, expected: String, patch: Map<String, Any?>) = withContext(Dispatchers.IO) {
        fun field(key: String) = (patch[key] as? String)?.trim()?.takeIf { it.length in 1..512 }
        fun number(key: String) = (patch[key] as? Number)?.toInt()?.takeIf { it in 1..9999 }
        val document = patch["lyrics"] as? String
        if (document != null) {
            if (expected != lyricRevision(row, lyrics.resolvedForPlayback(row))) {
                throw LibraryFailure("lyricsChanged", "Song or lyrics changed after review")
            }
            // One revision-checked operation per review row. The previous source
            // remains available through the existing lyrics undo action.
            lyrics.saveSelection(row, document, "Lyrics.json", edited = true, onlyMissing = true,
                aligned = patch["aligned"] == true, expectedOffset = 0)
            return@withContext true
        }
        if (expected != revision(row)) throw LibraryFailure("trackChanged", "Song changed after review")
        if (row.metadataEditedAtEpochMs != null) return@withContext false
        val artwork = (patch["artwork"] as? ByteArray)?.takeIf { row.artworkUri.isNullOrBlank() }?.let { bytes ->
            require(bytes.size in 1..4*1024*1024)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            require(bounds.outWidth in 1..4096 && bounds.outHeight in 1..4096)
            repository.persistIncomingArtwork(bytes) ?: throw LibraryFailure("invalidArtwork", "Cannot store cover")
        }
        repository.fillMissingMetadata(row, EchoTrackMetadataUpdate(
            row.id, row.title, field("artist") ?: row.artist, field("album"), field("albumArtist"),
            number("trackNumber"), number("discNumber"), number("year")?.takeIf { it >= 1000 },
            artworkUri = artwork, genre = field("genre"),
        ))
    }
}
