package app.echo.platform

import app.echo.android.data.toEchoTrack

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import app.echo.android.data.OriginalAudioSharePreparer
import app.echo.android.data.inspectLocalAudioTags
import app.echo.android.data.resolveIncomingAudioFileMimeType
import app.echo.android.data.readLocalAudioSampleRate
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.library.LibrarySource
import app.echo.android.model.playback.EchoTrackRef
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** System open/share works on the original resource and respects the sender's Android URI grant. */
internal class SystemAudioFiles(val context: Context, private val library: LocalLibrary) {
    private val resolver = context.contentResolver
    private val shares = OriginalAudioSharePreparer(context)

    @Suppress("DEPRECATION")
    fun filesFromIntent(intent: Intent): List<Uri> {
        val primary = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(
                if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM),
            )
            Intent.ACTION_SEND_MULTIPLE -> if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            } else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> return emptyList()
        }
        val clip = intent.clipData
        val extras = (0 until minOf(clip?.itemCount ?: 0, MaxFiles)).mapNotNull { clip?.getItemAt(it)?.uri }
        return (primary.asSequence().take(MaxFiles) + extras.asSequence()).filter { uri ->
            uri.scheme == "content" || uri.scheme == "file"
        }.distinct().take(MaxFiles).toList()
    }

    suspend fun resolve(uris: List<Uri>, flags: Int): List<EchoTrack> = withContext(Dispatchers.IO) {
        uris.mapNotNull { request ->
            try {
                val uri = readableAudioUri(request) ?: return@mapNotNull null
                val track = library.indexedAudio(uri) ?: resolveOne(uri) ?: return@mapNotNull null
                if (uri.scheme == "content" && flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION != 0) {
                    runCatching { resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                }
                track
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                null // Other files in a multi-item share may still be playable.
            }
        }
    }

    /** Only a device-file handle previously created by our offline-download storage is accepted here. */
    suspend fun offlineTrack(uri: Uri): EchoTrack? = withContext(Dispatchers.IO) {
        if (uri.scheme != "content" && uri.scheme != "file") return@withContext null
        resolver.openAssetFileDescriptor(uri, "r")?.use { } ?: return@withContext null
        library.indexedAudio(uri) ?: resolveOne(uri)
    }

    private fun readableAudioUri(uri: Uri): Uri? {
        val source = if (uri.scheme == "file") {
            val file = uri.path?.let(::File)?.canonicalFile ?: return null
            if (publicStorage.none { file.path.startsWith(it) } || !file.isFile) return null
            Uri.fromFile(file)
        } else uri
        return resolver.openAssetFileDescriptor(source, "r")?.use { source }
    }

    private fun fileName(uri: Uri): String {
        val name = if (uri.scheme == "content") {
            runCatching {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null }
            }.getOrNull()
        } else null
        return (name ?: uri.lastPathSegment.orEmpty()).take(512)
    }

    private fun resolveOne(uri: Uri): EchoTrack? {
        val fileName = fileName(uri)
        val mime = runCatching { resolver.getType(uri) }.getOrNull()
        val audioMime = resolveIncomingAudioFileMimeType(resolver, uri, fileName, mime) ?: return null
        val tags = try {
            resolver.inspectLocalAudioTags(uri)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            null
        }
        val digest = MessageDigest.getInstance("SHA-256").digest(uri.toString().toByteArray())
            .joinToString("") { "%02x".format(it) }
        val base = EchoTrack(
            id = "$INCOMING_AUDIO_ID_PREFIX$digest", uri = uri.toString(),
            title = tags?.tags?.title?.takeIf(String::isNotBlank) ?: fileName.substringBeforeLast('.'),
            artist = tags?.tags?.artist.orEmpty(), album = tags?.tags?.album,
            mimeType = tags?.verifiedMimeType ?: audioMime,
            durationMs = tags?.ape?.durationMs ?: 0L,
            sampleRateHz = tags?.ape?.sampleRateHz,
            artworkUri = library.persistIncomingArtwork(tags?.tags?.artworkBytes),
            fileName = fileName, source = LibrarySource.Unknown,
        )
        if (base.durationMs > 0 && base.sampleRateHz != null) return base
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(context, uri)
            base.copy(
                durationMs = base.durationMs.takeIf { it > 0 }
                    ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L,
                sampleRateHz = base.sampleRateHz ?: readLocalAudioSampleRate(resolver, uri, retriever),
            )
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: RuntimeException) {
            base.copy(sampleRateHz = base.sampleRateHz ?: readLocalAudioSampleRate(resolver, uri))
        } finally {
            runCatching { retriever.release() }
        }
    }

    suspend fun share(activity: Activity, trackId: String, opened: EchoTrackRef?) {
        val track = opened?.let {
            withContext(Dispatchers.IO) {
                val address = Uri.parse(it.uri)
                EchoTrack(it.id, it.uri, it.title, it.artist, it.album,
                    mimeType = runCatching { resolver.getType(address) }.getOrNull(),
                    fileName = fileName(address), source = LibrarySource.Unknown)
            }
        } ?: library.tools.files.track(trackId)?.toEchoTrack() ?: library.playbackTracks(listOf(trackId)).firstOrNull()
            ?: throw LibraryFailure("trackMissing", "The source audio is unavailable")
        val prepared = shares.prepare(listOf(track), includeLyrics = false, includeCovers = false,
            loadLyrics = { null }, onProgress = {})
        try {
            check(!activity.isFinishing && !activity.isDestroyed)
            activity.startActivity(Intent.createChooser(prepared.intent(), context.getString(R.string.echo_share_audio)))
        } catch (error: Exception) {
            prepared.discard()
            throw error
        }
    }

    private companion object {
        const val MaxFiles = 50
        val publicStorage = listOf("/storage/", "/mnt/media_rw/")
    }
}
