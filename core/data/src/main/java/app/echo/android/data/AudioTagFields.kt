package app.echo.android.data

import app.echo.android.model.library.EchoTrackMetadataUpdate
import java.io.InputStream

data class AudioTagFields(
    val title: String,
    val artist: String,
    val album: String?,
    val albumArtist: String?,
    val trackNumber: Int?,
    val discNumber: Int?,
    val year: Int?,
    val composer: String? = null,
    val lyrics: String? = null,
    val artworkBytes: ByteArray? = null,
    val artworkMime: String? = null,
    val replayGainTrackGainDb: Float? = null,
    val genre: String? = null,
    val genreModified: Boolean = false,
    val composerModified: Boolean = false,
    val musicRelations: app.echo.android.model.library.EchoMusicRelationMetadata = app.echo.android.model.library.EchoMusicRelationMetadata(),
    val rating: Int? = null,
    val trackTotal: Int? = null,
    val discTotal: Int? = null,
    val replayGainAlbumGainDb: Float? = null,
)

fun readLocalAudioTags(input: InputStream): AudioTagFields? =
    AudioFileTagRewriter.readFields(input)?.takeUnless { it.isBlank() }

data class AudioTagInspection(
    val tags: AudioTagFields?,
    val ape: EchoApeScanInfo?,
    val tailReadFailed: Boolean,
) {
    val verifiedMimeType: String? get() = ape?.let { EchoApeMetadata.MimeType }
}

fun inspectLocalAudioTags(input: InputStream): AudioTagInspection {
    var ape: EchoApeScanInfo? = null
    var tailReadFailed = false
    val tags = AudioFileTagRewriter.readFields(input, { ape = it }, { tailReadFailed = true })
    return AudioTagInspection(tags?.takeUnless(AudioTagFields::isBlank), ape, tailReadFailed)
}

/** ID3 encoding 0, ID3v1, WAV INFO, CUE and other text with no charset flag. */
fun decodeLegacyTagText(bytes: ByteArray): String? = TagTextDecoder.decode(bytes)

internal fun EchoTrackMetadataUpdate.toAudioTagFields(): AudioTagFields =
    AudioTagFields(
        title = title.trim(),
        artist = artist.trim(),
        album = album?.trim()?.takeIf { it.isNotBlank() },
        albumArtist = albumArtist?.trim()?.takeIf { it.isNotBlank() },
        trackNumber = trackNumber?.takeIf { it > 0 },
        discNumber = discNumber?.takeIf { it > 0 },
        year = year?.takeIf { it > 0 },
        composer = composer?.trim()?.takeIf { it.isNotBlank() },
        lyrics = lyrics,
        genre = genre,
    )

internal fun LibraryTrackEntity.toAudioTagFields(): AudioTagFields =
    AudioTagFields(
        title = title,
        artist = artist,
        album = album,
        albumArtist = albumArtist,
        trackNumber = trackNumber,
        discNumber = discNumber,
        year = year,
        composer = composer,
        genre = genre,
        musicRelations = decodeMusicRelationTags(musicRelationsJson),
        rating = embeddedRating,
    )

internal fun AudioTagFields.isBlank(): Boolean =
    title.isBlank() &&
        artist.isBlank() &&
        album.isNullOrBlank() &&
        albumArtist.isNullOrBlank() &&
        trackNumber == null &&
        discNumber == null &&
        year == null &&
        composer.isNullOrBlank() && genre.isNullOrBlank() && musicRelations.encoded() == null &&
        lyrics.isNullOrBlank() && (artworkBytes == null || artworkBytes.isEmpty()) && replayGainTrackGainDb == null &&
        rating == null && trackTotal == null && discTotal == null && replayGainAlbumGainDb == null

internal fun mergeAudioTags(preferred: AudioTagFields?, fallback: AudioTagFields?): AudioTagFields? {
    if (preferred == null || preferred.isBlank()) return fallback?.takeUnless { it.isBlank() }
    if (fallback == null || fallback.isBlank()) return preferred
    return AudioTagFields(
        title = preferred.title.ifBlank { fallback.title },
        artist = preferred.artist.ifBlank { fallback.artist },
        album = preferred.album?.takeIf { it.isNotBlank() } ?: fallback.album,
        albumArtist = preferred.albumArtist?.takeIf { it.isNotBlank() } ?: fallback.albumArtist,
        trackNumber = preferred.trackNumber ?: fallback.trackNumber,
        discNumber = preferred.discNumber ?: fallback.discNumber,
        year = preferred.year ?: fallback.year,
        composer = preferred.composer?.takeIf { it.isNotBlank() } ?: fallback.composer,
        lyrics = preferred.lyrics?.takeIf { it.isNotBlank() } ?: fallback.lyrics,
        artworkBytes = preferred.artworkBytes ?: fallback.artworkBytes,
        artworkMime = preferred.artworkMime ?: fallback.artworkMime,
        replayGainTrackGainDb = preferred.replayGainTrackGainDb ?: fallback.replayGainTrackGainDb,
        genre = preferred.genre?.takeIf { it.isNotBlank() } ?: fallback.genre,
        musicRelations = preferred.musicRelations.withFallback(fallback.musicRelations),
        rating = preferred.rating ?: fallback.rating,
        trackTotal = preferred.trackTotal ?: fallback.trackTotal,
        discTotal = preferred.discTotal ?: fallback.discTotal,
        replayGainAlbumGainDb = preferred.replayGainAlbumGainDb ?: fallback.replayGainAlbumGainDb,
    )
}

internal fun LibraryTrackEntity.withAudioTags(tags: AudioTagFields?): LibraryTrackEntity {
    val next = mergeAudioTags(preferred = tags, fallback = toAudioTagFields()) ?: return this
    val nextTitle = next.title.ifBlank { title }
    val nextArtist = next.artist.ifBlank { artist }
    if (
        nextTitle == title &&
        nextArtist == artist &&
        next.album == album &&
        next.albumArtist == albumArtist &&
        next.trackNumber == trackNumber &&
        next.discNumber == discNumber &&
        next.year == year &&
        next.composer == composer && next.genre == genre && next.musicRelations.encoded() == musicRelationsJson && next.rating == embeddedRating
    ) {
        return this
    }
    return copy(
        title = nextTitle,
        embeddedRating = next.rating, rating = localRating ?: next.rating ?: rating,
        artist = nextArtist,
        album = next.album,
        albumArtist = next.albumArtist,
        trackNumber = next.trackNumber,
        discNumber = next.discNumber,
        year = next.year,
        composer = next.composer ?: composer,
        genre = next.genre ?: genre,
        musicRelationsJson = next.musicRelations.encoded(),
    )
}

internal object LibraryWavTagPolicy {
    fun isWavContainer(mimeType: String?, fileNameOrUri: String? = null): Boolean {
        val mime = mimeType.orEmpty().substringBefore(';').trim().lowercase(java.util.Locale.ROOT)
        if (
            mime == "audio/wav" ||
            mime == "audio/x-wav" ||
            mime == "audio/wave" ||
            mime == "audio/vnd.wave"
        ) {
            return true
        }
        val name = fileNameOrUri.orEmpty().lowercase(java.util.Locale.ROOT).substringBefore('?')
        return listOf("wav", "wave", "bwf").any { name.endsWith(".$it") || name.contains(".$it%") }
    }
}
