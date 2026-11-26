package app.echo.android.data

import android.content.ContentResolver
import android.net.Uri
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer

/** Respect the asset slice when a provider exposes several documents from one descriptor. */
internal fun ContentResolver.openLocalTagInput(uri: Uri): InputStream? {
    val descriptor = openAssetFileDescriptor(uri, "r") ?: return null
    val stream = try {
        descriptor.createInputStream()
    } catch (error: Exception) {
        descriptor.close()
        throw error
    }
    val channel = stream.channel
    val start = descriptor.startOffset
    val length = descriptor.declaredLength
    val seekable = try { channel.position(); true } catch (_: IOException) { false }
    return object : FilterInputStream(stream), TagTailReader {
        override val canReadTail = seekable
        override fun tail(count: Int): ByteArray? {
            if (!seekable) return null
            val available = if (length >= 0) length else channel.size() - start
            if (available < count) return null
            val result = ByteBuffer.allocate(count)
            val offset = start + available - count
            while (result.hasRemaining()) {
                if (channel.read(result, offset + result.position()) <= 0) throw IOException("Incomplete audio tag tail")
            }
            return result.array()
        }
    }
}

fun ContentResolver.inspectLocalAudioTags(uri: Uri): AudioTagInspection? =
    openLocalTagInput(uri)?.use(::inspectLocalAudioTags)
