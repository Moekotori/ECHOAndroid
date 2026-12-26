package app.echo.platform

import android.content.ContentResolver
import android.graphics.BitmapFactory
import android.net.Uri
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.EmbeddedTagWriteResult
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.TrackMetadataUpdateResult
import app.echo.android.data.editableExtraTagName
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.library.CueProgram
import app.echo.android.model.library.EchoTrackMetadataUpdate
import app.echo.android.model.library.LibrarySource
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private val ReplayGainTagKeys = setOf("REPLAYGAIN_TRACK_GAIN", "REPLAYGAIN_ALBUM_GAIN")
private val OpusGainTagKeys = setOf("R128_TRACK_GAIN", "R128_ALBUM_GAIN")
private val ReplayGainPeakKeys = setOf("REPLAYGAIN_TRACK_PEAK", "REPLAYGAIN_ALBUM_PEAK")

internal fun Map<String, Any?>.editsReplayGain(): Boolean =
    (get("extraTags") as? Map<*, *>)?.keys?.any {
        it is String && editableExtraTagName(it).let { key -> key in ReplayGainTagKeys || key in OpusGainTagKeys }
    } == true

internal class LocalTrackTagEditor(
    private val repository: EchoLibraryRepository,
    private val resolver: ContentResolver,
) {
    suspend fun read(trackId: String): Map<String, Any?>? {
        require(trackId.isNotBlank())
        val track = repository.trackForLyrics(trackId)?.takeIf { it.isDeviceTrack() } ?: return null
        val editable = track.canEditTags()
        if (editable && repository.embeddedTagWritePreflight(trackId) == EmbeddedTagWriteResult.UnsupportedFormat) {
            throw LibraryFailure("unsupportedFormat", "This audio format cannot be written")
        }
        val tags = try {
            if (editable) repository.readEditableFileTags(track.contentUri) else null
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: SecurityException) {
            throw LibraryFailure("folderPermission", "Access to the audio file expired")
        } catch (_: Exception) {
            throw LibraryFailure("tagReadFailed", "Could not read the audio file")
        }
        return mapOf(
            "title" to (tags?.title?.takeIf { it.isNotBlank() } ?: track.title),
            "artist" to (tags?.artist?.takeIf { it.isNotBlank() } ?: track.artist),
            "album" to (if (tags != null) tags.album else track.album),
            "albumArtist" to (if (tags != null) tags.albumArtist else track.albumArtist),
            "genre" to (if (tags != null) tags.genre else track.genre),
            "composer" to (if (tags != null) tags.composer else track.composer),
            "trackNumber" to (if (tags != null) tags.trackNumber else track.trackNumber),
            "discNumber" to (if (tags != null) tags.discNumber else track.discNumber),
            "year" to (if (tags != null) tags.year else track.year),
            "lyrics" to tags?.lyrics,
            "artworkUri" to track.artworkUri,
            "hasEmbeddedArtwork" to (tags?.artworkBytes?.isNotEmpty() == true),
            "canEdit" to (editable || track.isMovement()),
            "extraTags" to if (!track.isMovement()) tags?.extraTags.orEmpty() else buildMap {
                val program = CueProgram.from(track.contentUri)
                if (program.isrc.isNotEmpty()) put("ISRC", listOf(program.isrc))
                if (program.catalog.isNotEmpty()) put("CATALOG", listOf(program.catalog))
                if (program.deEmphasis) put("FLAGS", listOf("PRE"))
                if (program.beforeFrames > 0) put("PREGAP", listOf("${program.beforeMs} ms"))
                if (program.afterFrames > 0) put("POSTGAP", listOf("${program.afterMs} ms"))
            },
            "extraTagOrigins" to tags?.extraTagOrigins.orEmpty().mapValues { it.value.toList() },
            "opusTags" to (tags?.opusTags == true || track.mimeType == "audio/opus" ||
                track.fileName?.endsWith(".opus", ignoreCase = true) == true),
        )
    }

    suspend fun save(trackId: String, patch: Map<String, Any?>): TrackMetadataUpdateResult = withContext(Dispatchers.IO) {
        require(trackId.isNotBlank() && patch.isNotEmpty() && patch.keys.all { it in EDITABLE_FIELDS })
        val track = repository.trackForLyrics(trackId)
            ?: throw LibraryFailure("trackMissing", "The song is no longer in the library")
        if (!track.canEditTags() && !track.isMovement()) throw LibraryFailure("notEditable", "Tag editing requires a whole local audio file")

        val extraTags = readExtraTags(patch["extraTags"])
        val year = patch.number("year", track.year, max = 9999)
        val date = extraTags["DATE"]
        val editedYear = date?.firstOrNull()?.take(4)?.toIntOrNull()
        require(date == null || "year" !in patch || year == editedYear)
        val removeArtwork = patch["removeArtwork"]?.also { require(it is Boolean) } == true
        val update = EchoTrackMetadataUpdate(
            trackId = trackId,
            title = patch.text("title")?.also { require(it.isNotEmpty()) } ?: track.title,
            artist = patch.text("artist")?.also { require(it.isNotEmpty()) } ?: track.artist,
            album = patch.text("album") ?: track.album,
            albumArtist = patch.text("albumArtist") ?: track.albumArtist,
            genre = patch.text("genre"),
            composer = patch.text("composer"),
            trackNumber = patch.number("trackNumber", track.trackNumber),
            discNumber = patch.number("discNumber", track.discNumber),
            year = if (date != null) editedYear else year,
            lyrics = patch.text("lyrics", limit = MAX_LYRICS_LENGTH, trim = false),
            extraTagEdits = extraTags,
            removeArtwork = removeArtwork,
            editedFields = patch.keys,
        )
        val artwork = patch["artworkBytes"]?.let { bytes ->
            require(!removeArtwork && bytes is ByteArray && bytes.size in 1..8 * 1024 * 1024)
            bytes
        }
        if (track.isMovement()) {
            if (update.lyrics != null || extraTags.isNotEmpty()) throw LibraryFailure("notEditable", "Use track lyrics for a CUE movement")
            val saved = repository.updateCueMetadata(update.copy(artworkUri = artwork?.let(::storeArtwork)), track.contentUri)
            return@withContext TrackMetadataUpdateResult(saved, if (saved) EmbeddedTagWriteResult.NotLocal else EmbeddedTagWriteResult.SourceChanged)
        }
        val uri = Uri.parse(track.contentUri)
        if (track.source == LibrarySource.Saf.id && uri.scheme == ContentResolver.SCHEME_CONTENT &&
            !canWriteDocument(uri)
        ) {
            throw LibraryFailure("folderWritePermission", "Select the music folder again to grant write access")
        }
        repository.embeddedTagWritePreflight(trackId)?.let { return@withContext TrackMetadataUpdateResult(false, it) }
        repository.updateTrackMetadata(update.copy(artworkUri = artwork?.let(::storeArtwork)))
    }

    private fun canWriteDocument(uri: Uri): Boolean = runCatching {
        resolver.openFileDescriptor(uri, "rw")?.use { true } ?: false
    }.getOrDefault(false)

    private fun storeArtwork(bytes: ByteArray): String {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw LibraryFailure("invalidArtwork", "The cover image could not be decoded")
        }
        return repository.persistIncomingArtwork(bytes)
            ?: throw LibraryFailure("writeFailed", "The cover image could not be stored")
    }

    private fun LibraryTrackEntity.isDeviceTrack() =
        source == LibrarySource.MediaStore.id || source == LibrarySource.Saf.id

    private fun LibraryTrackEntity.isMovement() = isDeviceTrack() && CueSheetPolicy.isCueTrackId(id) &&
        contentUri.contains("#echo-cue=")

    private fun LibraryTrackEntity.canEditTags() = isDeviceTrack() && !CueSheetPolicy.isCueTrackId(id) &&
        clipStartMs == 0L && clipEndMs == 0L

    private fun Map<String, Any?>.text(key: String, limit: Int = 4096, trim: Boolean = true): String? = get(key)?.let {
        require(it is String && it.length <= limit && '\u0000' !in it)
        if (trim) it.trim() else it
    }

    private fun Map<String, Any?>.number(key: String, current: Int?, max: Int = Int.MAX_VALUE): Int? {
        val value = get(key) ?: return current
        require(value is Int && value in 0..max)
        return value.takeIf { it > 0 }
    }

    private fun readExtraTags(raw: Any?): Map<String, List<String>> {
        if (raw == null) return emptyMap()
        require(raw is Map<*, *> && raw.size <= 256)
        var remaining = 256 * 1024
        return buildMap {
            for ((name, entries) in raw) {
                require(name is String && entries is List<*> && entries.size <= 32)
                val key = requireNotNull(editableExtraTagName(name))
                require(key !in this)
                val values = entries.map { entry ->
                    require(entry is String && entry.isNotBlank() && entry.length <= 4096 && '\u0000' !in entry)
                    remaining -= entry.length
                    require(remaining >= 0)
                    entry.trim()
                }
                put(key, when (key) {
                    "TRACKTOTAL", "DISCTOTAL" -> {
                        require(values.size <= 1)
                        values.map { value ->
                            val number = requireNotNull(value.toIntOrNull())
                            require(number in 1..65535)
                            number.toString()
                        }
                    }
                    "DATE" -> {
                        require(values.size <= 1 && values.all { DATE.matches(it) && it.take(4).toInt() > 0 })
                        values
                    }
                    in ReplayGainTagKeys -> {
                        require(values.size <= 1)
                        values.map { value ->
                            val db = REPLAY_GAIN.matchEntire(value)?.groupValues?.get(1)?.toDoubleOrNull()
                            require(db != null && db in -40.0..20.0)
                            String.format(Locale.ROOT, "%+.2f dB", db)
                        }
                    }
                    in OpusGainTagKeys -> {
                        require(values.size <= 1)
                        values.map { value -> requireNotNull(value.toShortOrNull()).toString() }
                    }
                    in ReplayGainPeakKeys -> {
                        require(values.size <= 1)
                        values.onEach { value ->
                            val peak = value.toDoubleOrNull()
                            require(peak != null && peak.isFinite() && peak >= 0)
                        }
                    }
                    else -> values
                })
            }
        }
    }

    private companion object {
        // Keep in sync with LocalTrackTags.maxLyricsLength in the Dart channel contract.
        const val MAX_LYRICS_LENGTH = 256 * 1024
        val EDITABLE_FIELDS = setOf(
            "title", "artist", "album", "albumArtist", "genre", "composer", "trackNumber",
            "discNumber", "year", "lyrics", "artworkBytes", "removeArtwork", "extraTags",
        )
        val DATE = Regex("[0-9]{4}(-[0-9]{2}(-[0-9]{2}(T[0-9:]+)?)?)?")
        val REPLAY_GAIN = Regex("([+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+))(?:\\s*dB)?", RegexOption.IGNORE_CASE)
    }
}
