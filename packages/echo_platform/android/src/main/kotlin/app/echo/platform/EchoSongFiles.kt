package app.echo.platform

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import app.echo.android.data.incomingAudioMimeType
import app.echo.android.model.library.CueSheetPolicy
import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.file.Files

internal class EchoSongFiles(private val context: Context, library: LocalLibrary) {
    private val resolver = context.contentResolver
    private val owner = context.packageName
    private val tracks = library.sharedTracks()
    private val media = PhoneSharedMedia(resolver)
    private val privateMusic = File(context.filesDir, "received-songs")

    // Normal cancellation closes its handle. A killed process cannot run that cleanup.
    // Run once before opening any sink, including when multiple engines attach.
    fun recoverInterrupted() = synchronized(recoveryLock) {
        if (recovered) return@synchronized
        if (Build.VERSION.SDK_INT < 29) {
            privateMusic.listFiles()?.filter {
                it.isFile && it.name.startsWith("echo-song-") && it.name.endsWith(".part")
            }?.forEach { it.delete() }
        }
        recovered = true
        if (Build.VERSION.SDK_INT < 30) return@synchronized
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val selection = "is_pending = 1 AND owner_package_name = ? AND relative_path IN (?, ?)"
        val args = arrayOf(owner, "Music/ECHO/Received/", "Download/ECHO/Received/")
        val query = android.os.Bundle().apply {
            putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
            putStringArray(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
        }
        resolver.query(collection, arrayOf("_id"), query, null)?.use { rows ->
            while (rows.moveToNext()) {
                val uri = android.content.ContentUris.withAppendedId(collection, rows.getLong(0))
                resolver.delete(uri, selection, args)
            }
        }
        Unit
    }

    suspend fun openTrack(id: String): SongSource {
        require(id.isNotBlank() && id.toByteArray().size <= 1024)
        val row = tracks.track(id) ?: throw LibraryFailure("trackMissing", "Local song was not found")
        if (CueSheetPolicy.isCueTrackId(row.id) || row.clipStartMs > 0 || row.clipEndMs > 0) {
            return kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                val wave = try {
                    app.echo.android.playback.EchoCueWave.render(context, row.contentUri, row.clipStartMs, row.clipEndMs)
                } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                catch (_: Exception) { throw LibraryFailure("trackUnreadable", "Cannot render this CUE movement") }
                val name = movementName(row.trackNumber, row.title)
                validateName(name)
                SongSource(name, wave.length(), wave.inputStream())
            }
        }
        val uri = CueSheetPolicy.playbackUri(row.contentUri)
        val name = row.fileName ?: displayName(Uri.parse(uri))
            ?: throw LibraryFailure("songNameUnavailable", "Local song filename is unavailable")
        validateName(name)
        val body = media.open(uri, 0)
            ?: throw LibraryFailure("trackUnreadable", "The original audio file is unreadable")
        val size = body.totalLength
        if (size == null || size !in 1..MAX_BYTES) {
            body.close()
            throw LibraryFailure("songSizeUnavailable", "Local song size is unavailable")
        }
        return SongSource(name, size, body.stream)
    }

    fun begin(name: String, size: Long, downloads: Boolean = false): PendingSong {
        validateName(name)
        require(size in 1..MAX_BYTES)
        runCatching { recoverInterrupted() }
        val volume = if (Build.VERSION.SDK_INT < 29) privateMusic.parentFile!!
            else android.os.Environment.getExternalStorageDirectory()
        if (android.os.StatFs(volume.absolutePath).availableBytes < size) {
            throw LibraryFailure("songStorageFull", "Not enough space for the original audio file")
        }
        if (Build.VERSION.SDK_INT < 29) return beginPrivate(name, size)
        val mime = incomingAudioMimeType(name, null) ?: "audio/mp4"
        val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        fun insert(collectionUri: Uri, type: String, directory: String): Uri =
            checkNotNull(resolver.insert(collectionUri, ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, type)
                put(MediaStore.MediaColumns.RELATIVE_PATH, directory)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }))

        // Some MediaProviders reject audio/x-dsf and audio/x-dff in Audio.Media.
        // Downloads accepts the original filename and our scanner indexes it by extension.
        fun insertDownload() = insert(MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
            "application/octet-stream", "Download/ECHO/Received/")
        val uri = if (downloads) insertDownload() else try {
            insert(collection, mime, "Music/ECHO/Received/")
        } catch (_: IllegalArgumentException) {
            insertDownload()
        }
        val discard = { runCatching { resolver.delete(uri, null, null) }; Unit }
        return try {
            val fd = checkNotNull(resolver.openFileDescriptor(uri, "w"))
            PendingSong(ParcelFileDescriptor.AutoCloseOutputStream(fd), size, discard) {
                check(resolver.update(uri, ContentValues().apply {
                    put(MediaStore.Audio.Media.IS_PENDING, 0)
                }, null, null) == 1)
                songValue(displayName(uri) ?: name, size, uri)
            }
        } catch (error: Exception) {
            discard()
            throw error
        }
    }

    private fun beginPrivate(name: String, size: Long): PendingSong {
        check(privateMusic.isDirectory || privateMusic.mkdirs())
        val temp = File.createTempFile("echo-song-", ".part", privateMusic)
        val discard = { temp.delete(); Unit }
        return try {
            PendingSong(FileOutputStream(temp), size, discard) {
                val stem = name.substringBeforeLast('.')
                val extension = name.substringAfterLast('.')
                synchronized(legacyWrites) {
                    var target = File(privateMusic, name)
                    var suffix = 1
                    while (target.exists()) {
                        check(suffix <= 10_000)
                        target = File(privateMusic, "${stem.take(220)} (${suffix++}).$extension")
                    }
                    Files.move(temp.toPath(), target.toPath())
                    songValue(target.name, size, Uri.fromFile(target))
                }
            }
        } catch (error: Exception) {
            discard()
            throw error
        }
    }

    private fun displayName(uri: Uri): String? = runCatching {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    }.getOrNull()

    private fun songValue(name: String, size: Long, uri: Uri) =
        mapOf("name" to name, "size" to size, "handle" to uri.toString())

    private fun validateName(name: String) {
        require(name.length in 1..240 &&
            name.none { it.isISOControl() || it in "/\\:*?\"<>|" } &&
            name.substringAfterLast('.', "").lowercase(java.util.Locale.ROOT) in extensions)
    }

    private companion object {
        const val MAX_BYTES = 64L * 1024 * 1024 * 1024
        val extensions = setOf("mp3", "flac", "wav", "m4a", "mp4", "aac", "ogg", "opus", "aif", "aiff",
            "alac", "ape", "wv", "wma", "tta", "dsf", "dff", "dsd", "tak", "fla", "adts", "oga", "m4b",
            "m4r", "wave", "bwf", "rf64", "w64", "aifc", "asf", "dts")
        val legacyWrites = Any()
        val recoveryLock = Any()
        var recovered = false
    }
}

internal class SongSource(val name: String, val size: Long, private val stream: InputStream) : Closeable {
    private var remaining = size

    fun read(): ByteArray {
        if (remaining == 0L) return ByteArray(0)
        val buffer = ByteArray(minOf(remaining, SONG_CHUNK_BYTES.toLong()).toInt())
        val count = stream.read(buffer)
        if (count > 0) remaining -= count
        return when {
            count < 0 -> ByteArray(0)
            count == buffer.size -> buffer
            else -> buffer.copyOf(count)
        }
    }

    override fun close() = stream.close()
}

internal class PendingSong(
    private val stream: FileOutputStream,
    private val size: Long,
    private val discard: () -> Unit,
    private val publish: () -> Map<String, Any>,
) : Closeable {
    private var written = 0L
    private var published = false

    fun write(chunk: ByteArray) {
        require(chunk.size in 1..SONG_CHUNK_BYTES && written + chunk.size <= size)
        stream.write(chunk)
        written += chunk.size
    }

    fun commit(): Map<String, Any> {
        check(written == size)
        stream.fd.sync()
        stream.close()
        return publish().also { published = true }
    }

    override fun close() {
        runCatching { stream.close() }
        if (!published) discard()
    }
}

internal const val SONG_CHUNK_BYTES = 128 * 1024

internal fun movementName(number: Int?, title: String): String {
    val clean = title.filterNot { it.isISOControl() || it in "/\\:*?\"<>|" }.trim(' ', '.')
        .take(120).trimEnd { it.isHighSurrogate() }.ifBlank { "Track" }
    return (number?.toString()?.padStart(2, '0') ?: "Track") + " - " + clean + ".wav"
}
