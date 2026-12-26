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
    val plan = EchoLinkCastPolicy.plan(tracks, startIndex = 0, sourceRanges = true).let { plan ->
        if (plan is EchoLinkCastPlan.LocalHttp && plan.tracks.any {
            (it.clipStartMs > 0 || it.clipEndMs > 0 || CueSheetPolicy.isCueTrackId(it.id)) && !it.canRenderCue()
        }) EchoLinkCastPlan.Blocked(app.echo.android.connect.EchoLinkCastBlockReason.ClippedTrack) else plan
    }
}

internal fun EchoLinkCastSourceTrack.canRenderCue(): Boolean = CueSheetPolicy.isCueTrackId(id) &&
    EchoLinkCastPolicy.isLocalFileUri(uri) && (CueSheetPolicy.clipRangeUs(uri) != null ||
    (clipStartMs >= 0 && (clipEndMs > clipStartMs || clipStartMs > 0 && clipEndMs == 0L)))

internal fun EchoLinkCastSourceTrack.castPublication(
    peer: String,
    catalog: EchoLinkCastPublication? = null,
): EchoLinkCastPublication {
    val mediaUri = CueSheetPolicy.playbackUri(uri)
    val artwork = artworkUri?.takeIf(EchoLinkCastPolicy::isLocalFileUri)
        ?: catalog?.artworkUrl
    val wave = canRenderCue()
    val waveUri = if (!wave) null else if (CueSheetPolicy.clipRangeUs(uri) != null) uri else
        CueSheetPolicy.contentUri(mediaUri, 1, app.echo.android.model.library.CueClipRangeUs(
            clipStartMs * 1000, clipEndMs.takeIf { it > clipStartMs }?.times(1000)))
    val streamMime = if (wave) "audio/wav" else catalog?.format?.mimeType ?: catalog?.mimeType ?: mimeType
    val streamFormat = EchoLinkCastFormat.fromTrack(mediaUri, streamMime, sampleRateHz, bitDepth, channelCount, codec)
    return EchoLinkCastPublication(
        token = EchoLinkCastPolicy.newToken(),
        trackId = id,
        peerHost = peer,
        uri = waveUri ?: mediaUri,
        title = title.take(512),
        artist = artist.take(512),
        album = album?.take(512),
        durationMs = durationMs,
        mimeType = streamMime,
        artworkUrl = artwork,
        artworkToken = artwork?.let { EchoLinkCastPolicy.newToken() },
        format = if (wave) EchoLinkCastFormat.fromTrack("cue.wav", "audio/wav", sampleRateHz, 16, channelCount, "pcm")
            else EchoLinkCastFormat.merge(catalog?.format, streamFormat),
    )
}
