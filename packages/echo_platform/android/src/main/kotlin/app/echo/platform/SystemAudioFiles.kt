package app.echo.platform

import app.echo.android.data.toEchoTrack
import app.echo.android.data.toLibraryTrackEntity
import app.echo.android.data.DocumentSiblingFiles
import app.echo.android.data.TransientCueTracks
import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.model.library.CueSheet
import app.echo.android.model.library.CueSheetPolicy
import android.provider.DocumentsContract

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
        val opened = uris.take(MaxFiles).mapNotNull { request ->
            try {
                val uri = readableAudioUri(request) ?: return@mapNotNull null
                if (uri.scheme == "content" && flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION != 0) {
                    runCatching { resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                }
                fileName(uri) to uri
            } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
        }
        val explicit = opened.filter { it.first.endsWith(".cue", true) }
        val audio = opened.filterNot { it.first.endsWith(".cue", true) || isLyric(it.first) }
        val attachments = opened.filter { isLyric(it.first) }.groupBy({ it.first }, { it.second })
            .mapNotNull { (name, values) -> values.singleOrNull()?.let { name to it } }.toMap()
        val sheets = mutableMapOf<Uri, MutableList<CueSheet>>()
        val sources = audio.toMutableList()
        // Only match names against sender-provided resources or an existing directory grant.
        // Never turn a FILE field in a document into an unrestricted path or URL.
        val cues = if (explicit.isNotEmpty()) explicit else audio.flatMap { (name, uri) ->
            siblings(uri, listOf(".cue")).filter { it.first.substringBeforeLast('.').equals(name.substringBeforeLast('.'), true) }
        }.distinctBy { it.second }
        for ((sheetName, sheetUri) in cues.take(MaxFiles)) {
            val candidates = (if (explicit.isNotEmpty() && audio.isEmpty()) siblings(sheetUri, cueExtensions) else audio)
                .groupBy({ it.first }, { it.second }).mapNotNull { (name, list) -> list.singleOrNull()?.let { name to it } }.toMap()
            val mapped = try {
                resolver.openInputStream(sheetUri)?.use { TransientCueTracks.readSheet(it, sheetName, candidates.keys) }
            } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
            for ((name, sheet) in mapped.orEmpty()) {
                val uri = candidates[name] ?: continue
                sheets.getOrPut(uri) { mutableListOf() }.add(sheet)
                if (audio.isEmpty() && sources.size < MaxFiles) sources += name to uri
            }
        }
        val queue = mutableListOf<EchoTrack>()
        for ((_, uri) in sources.distinctBy { it.second }) {
            try {
                val indexed = library.indexedMovements(uri)
                if (indexed.isNotEmpty()) { queue += indexed; continue }
                val base = library.indexedAudio(uri) ?: resolveOne(uri) ?: continue
                val sheet = sheets[uri]?.singleOrNull() ?: try { TransientCueTracks.embedded(resolver, base) }
                    catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
                val tracks = sheet?.let { TransientCueTracks.expand(base, it) }.orEmpty().ifEmpty { listOf(base) }
                for (track in tracks) {
                    if (queue.size >= CueSheetPolicy.MaxTracks) break
                    if (track.id.startsWith(INCOMING_AUDIO_ID_PREFIX) && attachments.isNotEmpty()) {
                        synchronized(associated) {
                            if (associated.size >= 64) associated.remove(associated.keys.first())
                            associated[track.uri.substringBefore('#')] = attachments
                        }
                    }
                    queue += track
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* Keep unrelated files in a multi-item share playable. */ }
        }
        queue.take(CueSheetPolicy.MaxTracks)
    }

    private val associated = linkedMapOf<String, Map<String, Uri>>()
    private fun isLyric(name: String) = EchoLyricsParser.fileExtensions.any { name.endsWith(it, true) }
    private val cueExtensions = listOf(".wav", ".wave", ".flac", ".fla", ".tak", ".ape", ".wv", ".tta",
        ".mp3", ".m4a", ".ogg", ".opus", ".aiff", ".aif")

    private fun siblings(uri: Uri, extensions: List<String>): List<Pair<String, Uri>> = try {
        if (uri.scheme == "file") {
            val parent = File(requireNotNull(uri.path)).parentFile?.canonicalFile
            parent?.listFiles().orEmpty().asSequence().take(4096).filter { file ->
                file.isFile && extensions.any { file.name.endsWith(it, true) } && file.canonicalFile.parentFile == parent
            }.map { it.name to Uri.fromFile(it) }.toList()
        } else {
            val scoped = if (DocumentsContract.isTreeUri(uri)) uri else {
                val id = DocumentsContract.getDocumentId(uri)
                resolver.persistedUriPermissions.asSequence().filter { it.isReadPermission && it.uri.authority == uri.authority &&
                    DocumentsContract.isTreeUri(it.uri) }.map { DocumentsContract.buildDocumentUriUsingTree(it.uri, id) }
                    .firstOrNull { DocumentSiblingFiles.directoryKey(it) != null } ?: uri
            }
            DocumentSiblingFiles.read(resolver, scoped, extensions)?.takeIf { it.complete }?.files.orEmpty().map { it.name to it.uri }
        }
    } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { emptyList() }

    suspend fun openedLyrics(item: EchoTrackRef): Map<String, Any?>? = withContext(Dispatchers.IO) {
        val raw = CueSheetPolicy.playbackUri(item.uri)
        val uri = Uri.parse(raw)
        if (uri.scheme !in setOf("file", "content") || !item.id.startsWith(INCOMING_AUDIO_ID_PREFIX)) return@withContext null
        val row = EchoTrack(item.id, item.uri, item.title, item.artist, item.album, fileName = fileName(uri),
            clipStartMs = item.clipStartMs, clipEndMs = item.clipEndMs, durationMs = item.durationMs,
            source = LibrarySource.Unknown).toLibraryTrackEntity()
        val files = synchronized(associated) { associated[raw] }.orEmpty()
        library.trackLyrics.resolvedLocal(row, files)?.toChannel()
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
