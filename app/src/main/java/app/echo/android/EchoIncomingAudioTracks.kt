package app.echo.android

import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.readLocalAudioSampleRate
import app.echo.android.data.inspectLocalAudioTags
import app.echo.android.data.toEchoTrack
import app.echo.android.data.isSupportedIncomingAudioFile
import app.echo.android.data.incomingAudioMimeType
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.library.LibrarySource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

fun tryTakePersistableReadPermission(context: Context, uri: Uri) {
    if (uri.scheme != "content") return
    runCatching {
        context.contentResolver.takePersistableUriPermission(
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION,
        )
    }
}

suspend fun resolveIncomingAudioTrack(
    context: Context,
    repository: EchoLibraryRepository,
    uri: Uri,
): EchoTrack? {
    val content = uri.toString()
    if (content.isBlank()) return null
    EchoIncomingAudio.libraryTrackIdForMediaStoreUri(uri)?.let { trackId ->
        repository.trackById(trackId)?.toEchoTrack()?.let { return it }
    }
    repository.trackByContentUri(content)?.toEchoTrack()?.let { return it }
    return withContext(Dispatchers.IO) { readStandaloneIncomingTrack(context, uri, repository::persistIncomingArtwork) }
}

private fun readStandaloneIncomingTrack(
    context: Context,
    uri: Uri,
    persistArtwork: (ByteArray?) -> String?,
): EchoTrack? {
    val file = incomingFileFacts(context, uri)
    val name = file?.name ?: uri.lastPathSegment.orEmpty()
    val providerMime = if (uri.scheme == "content") runCatching { context.contentResolver.getType(uri) }.getOrNull() else null
    if (!isSupportedIncomingAudioFile(name, providerMime)) return null
    val resolvedMime = incomingAudioMimeType(name, providerMime)
    val fallbackTitle = name
        .substringBeforeLast('.')
        .takeIf { it.isNotBlank() }
        ?: uri.lastPathSegment?.substringBeforeLast('.')
        ?: context.getString(R.string.unknown_track)
    val inspection = runCatching { context.contentResolver.inspectLocalAudioTags(uri) }
        .onFailure { if (it is CancellationException) throw it }.getOrNull()
    val fileTags = inspection?.tags
    val base = EchoTrack(
        id = EchoIncomingAudio.incomingTrackId(uri),
        uri = uri.toString(),
        title = fileTags?.title?.takeIf { it.isNotBlank() } ?: fallbackTitle,
        artist = fileTags?.artist?.takeIf { it.isNotBlank() } ?: context.getString(R.string.unknown_artist),
        album = fileTags?.album,
        albumArtist = fileTags?.albumArtist,
        artworkUri = persistArtwork(fileTags?.artworkBytes),
        trackNumber = fileTags?.trackNumber,
        discNumber = fileTags?.discNumber,
        year = fileTags?.year,
        composer = fileTags?.composer,
        genre = fileTags?.genre,
        mimeType = inspection?.verifiedMimeType ?: resolvedMime,
        durationMs = inspection?.ape?.durationMs ?: 0L,
        sampleRateHz = inspection?.ape?.sampleRateHz,
        sizeBytes = file?.size ?: 0L,
        fileName = name.takeIf(String::isNotBlank),
        source = LibrarySource.Unknown,
        rating = fileTags?.rating ?: 0,
    )
    if (inspection?.ape != null) return base
    val retriever = MediaMetadataRetriever()
    return try {
        retriever.setDataSource(context, uri)
        val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            ?.toLongOrNull()
            ?.takeIf { it > 0L }
            ?: 0L
        val sampleRateHz = readLocalAudioSampleRate(context.contentResolver, uri, retriever)
        base.copy(
            title = fileTags?.title?.takeIf { it.isNotBlank() }
                ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)?.takeIf { it.isNotBlank() }
                ?: base.title,
            artist = fileTags?.artist?.takeIf { it.isNotBlank() }
                ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)?.takeIf { it.isNotBlank() }
                ?: base.artist,
            album = base.album ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM),
            albumArtist = base.albumArtist ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST),
            artworkUri = base.artworkUri ?: persistArtwork(runCatching { retriever.embeddedPicture }.getOrNull()),
            trackNumber = base.trackNumber ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)
                ?.substringBefore('/')?.trim()?.toIntOrNull()?.takeIf { it > 0 },
            discNumber = base.discNumber ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER)
                ?.substringBefore('/')?.trim()?.toIntOrNull()?.takeIf { it > 0 },
            year = base.year ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR)
                ?.take(4)?.toIntOrNull()?.takeIf { it > 0 },
            composer = base.composer ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_COMPOSER),
            genre = base.genre ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_GENRE),
            durationMs = durationMs,
            mimeType = base.mimeType ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE),
            sampleRateHz = sampleRateHz,
        )
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: RuntimeException) {
        base.copy(sampleRateHz = readLocalAudioSampleRate(context.contentResolver, uri))
    } finally {
        retriever.release()
    }
}

private data class IncomingFileFacts(val name: String?, val size: Long)

private fun incomingFileFacts(context: Context, uri: Uri): IncomingFileFacts? {
    if (uri.scheme == "file") return uri.path?.let { path ->
        val file = java.io.File(path)
        IncomingFileFacts(file.name, file.length())
    }
    if (uri.scheme != "content") return null
    return runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
            ?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null
                val name = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let(cursor::getString)
                val size = cursor.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 && !cursor.isNull(it) }
                    ?.let(cursor::getLong)?.coerceAtLeast(0) ?: 0L
                IncomingFileFacts(name, size)
            }
    }.getOrNull()
}
