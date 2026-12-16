package app.echo.platform

import app.echo.android.connect.EchoLinkCastFormat
import app.echo.android.connect.EchoLinkCastPlan
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.connect.EchoLinkCastPublication
import app.echo.android.connect.EchoLinkCastSourceTrack
import app.echo.android.model.library.CueSheetPolicy

/** The legacy Android cast window and the selection that may be paused after startup. */
internal class LanCastQueue(
    tracks: List<EchoLinkCastSourceTrack>,
    val positionMs: Long,
    val isCurrent: () -> Boolean,
    val pause: () -> Unit,
) {
    val plan = EchoLinkCastPolicy.plan(tracks, startIndex = 0)
}

internal fun EchoLinkCastSourceTrack.castPublication(
    peer: String,
    catalog: EchoLinkCastPublication? = null,
): EchoLinkCastPublication {
    val mediaUri = CueSheetPolicy.playbackUri(uri)
    val artwork = artworkUri?.takeIf(EchoLinkCastPolicy::isLocalFileUri)
        ?: catalog?.artworkUrl
    val streamMime = catalog?.format?.mimeType ?: catalog?.mimeType ?: mimeType
    val streamFormat = EchoLinkCastFormat.fromTrack(mediaUri, streamMime, sampleRateHz, bitDepth, channelCount, codec)
    return EchoLinkCastPublication(
        token = EchoLinkCastPolicy.newToken(),
        trackId = id,
        peerHost = peer,
        uri = mediaUri,
        title = title.take(512),
        artist = artist.take(512),
        album = album?.take(512),
        durationMs = durationMs,
        mimeType = streamMime,
        artworkUrl = artwork,
        artworkToken = artwork?.let { EchoLinkCastPolicy.newToken() },
        format = EchoLinkCastFormat.merge(catalog?.format, streamFormat),
    )
}
