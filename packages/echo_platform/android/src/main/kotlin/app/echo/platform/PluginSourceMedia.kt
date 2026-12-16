package app.echo.platform

import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.EchoPluginPlayback
import app.echo.android.plugin.PluginSourceStream
import app.echo.android.plugin.PluginSourceTrack
import java.util.UUID
import java.util.concurrent.TimeUnit
import okhttp3.Request

// These extras stay with the live Media3 item. The session store excludes plugin items.
internal data class PluginSourceMedia(
    val pluginId: String,
    val artworkUrl: String?,
    val lrc: String?,
) {
    companion object {
        private const val Owner = "app.echo.plugin.source.owner"
        private const val Artwork = "app.echo.plugin.source.artwork"
        private const val Lyrics = "app.echo.plugin.source.lrc"

        fun extras(pluginId: String, stream: PluginSourceStream): Bundle = Bundle().apply {
            putString(Owner, pluginId)
            putString(Artwork, stream.artworkUrl)
            putString(Lyrics, stream.lrc)
        }

        fun from(item: MediaItem?): PluginSourceMedia? {
            if (item == null || !item.mediaId.startsWith(PLUGIN_SOURCE_MEDIA_ID_PREFIX)) return null
            val extras = item.mediaMetadata.extras ?: return null
            return PluginSourceMedia(extras.getString(Owner) ?: return null, extras.getString(Artwork), extras.getString(Lyrics))
        }
    }
}

internal enum class PluginSourceQueueMode { Replace, Next, Append }

@UnstableApi
internal data class PluginSourceHandle(val pluginId: String, val trackId: String) {
    fun toUri(): Uri = Uri.Builder().scheme(EchoPluginPlayback.Scheme).authority("track")
        .appendPath(pluginId).appendPath(trackId).build()

    companion object {
        fun from(item: MediaItem): PluginSourceHandle? {
            val uri = item.localConfiguration?.uri ?: return null
            if (!item.mediaId.startsWith(PLUGIN_SOURCE_MEDIA_ID_PREFIX) ||
                uri.scheme != EchoPluginPlayback.Scheme || uri.authority != "track") return null
            val parts = uri.pathSegments
            if (parts.size != 2 || !PluginSourceTrack.isValidId(parts[1])) return null
            return PluginSourceHandle(parts[0], parts[1])
        }
    }
}

@UnstableApi
internal fun PluginSourceTrack.toQueueItem(pluginId: String): MediaItem = MediaItem.Builder()
    .setMediaId(PLUGIN_SOURCE_MEDIA_ID_PREFIX + UUID.randomUUID())
    .setUri(PluginSourceHandle(pluginId, id).toUri())
    .setMediaMetadata(MediaMetadata.Builder()
        .setTitle(title)
        .setArtist(artist)
        .setAlbumTitle(album)
        .apply { if (durationMs > 0) setDurationMs(durationMs) }
        .build())
    .build()

@UnstableApi
internal fun MediaItem.withPluginStream(pluginId: String, stream: PluginSourceStream): MediaItem {
    val uri = Uri.parse(stream.url)
    val mimeType = if (uri.lastPathSegment?.endsWith(".m3u8", ignoreCase = true) == true) {
        MimeTypes.APPLICATION_M3U8
    } else stream.mimeType
    return buildUpon()
        .setUri(uri)
        .setMimeType(mimeType)
        .setMediaMetadata(mediaMetadata.buildUpon()
            .setExtras(Bundle(mediaMetadata.extras ?: Bundle.EMPTY).apply {
                putAll(PluginSourceMedia.extras(pluginId, stream))
                localConfiguration?.uri?.takeIf { it.scheme == EchoPluginPlayback.Scheme }?.let { handle ->
                    putString(EchoPluginPlayback.RecoveryUriKey, handle.toString())
                }
            })
            .build())
        .build()
}

private val artworkHttp = cloudDirectoryHttp.newBuilder()
    .callTimeout(4, TimeUnit.SECONDS)
    .build()

internal suspend fun readPluginSourceArtwork(url: String): ByteArray? =
    artworkHttp.readCloud(Request.Builder().url(url).build()) { response ->
        if (!response.isSuccessful) return@readCloud null
        val bytes = response.body?.byteStream()?.use { it.readBytesBounded(512 * 1024) } ?: return@readCloud null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        bytes.takeIf { bounds.outWidth in 1..1024 && bounds.outHeight in 1..1024 }
    }
