package app.echo.android.connect

import app.echo.android.model.connect.EchoRemoteAudioFormat
import app.echo.android.model.connect.EchoRemoteCommand
import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.connect.EchoRemoteStreamItem
import app.echo.android.model.connect.EchoRemoteTrack
import org.json.JSONArray
import org.json.JSONObject

internal fun EchoRemoteCommand.toJson(): JSONObject {
    val json = JSONObject()
    when (this) {
        EchoRemoteCommand.PlayPause -> json.put("command", "playPause")
        EchoRemoteCommand.Next -> json.put("command", "next")
        EchoRemoteCommand.Previous -> json.put("command", "previous")
        EchoRemoteCommand.Stop -> json.put("command", "stop")
        is EchoRemoteCommand.PlayQueueItem -> json.put("command", "playQueueItem").put("queueId", queueId)
        is EchoRemoteCommand.RemoveQueueItem -> json.put("command", "removeQueueItem").put("queueId", queueId)
        is EchoRemoteCommand.SetPlaybackRate -> json.put("command", "setPlaybackRate").put("rate", rate.coerceIn(0.5f, 2f))
        is EchoRemoteCommand.QueueMove -> json.put("command", "queueMove").put("queueId", queueId)
            .put("toIndex", toIndex).put("expectedRevision", expectedRevision)
        is EchoRemoteCommand.SeekTo -> {
            json.put("command", "seekTo")
            json.put("positionMs", positionMs)
            json.putOpt("playbackId", playbackId)
        }
        is EchoRemoteCommand.SetVolume -> {
            json.put("command", "setVolume")
            json.put("volume", volume.coerceIn(0f, 1f))
        }
        is EchoRemoteCommand.SetPlaybackOrder -> {
            json.put("command", "setPlaybackOrder")
            json.put("mode", mode.wireValue)
        }
        is EchoRemoteCommand.PlayTrackOnPc -> {
            json.put("command", "playTrack")
            json.put("trackId", trackId)
            json.put("output", "pc")
        }
        is EchoRemoteCommand.HandoffToPc -> {
            json.put("command", "handoff")
            json.put("trackId", trackId)
            json.put("positionMs", positionMs)
            json.put("target", "pc")
        }
        is EchoRemoteCommand.QueueReplace -> {
            json.put("command", "queueReplace")
            json.put("trackIds", JSONArray(trackIds))
            json.put("startTrackId", startTrackId)
            json.put("output", "pc")
            startIndex?.let { json.put("startIndex", it) }
            positionMs?.let { json.put("positionMs", it) }
        }
        is EchoRemoteCommand.PlayRemoteStream -> {
            json.put("command", "playRemoteStream")
            json.put("target", "pc")
            json.put("quality", EchoLinkCastPolicy.QualityOriginal)
            json.put("positionMs", positionMs.coerceAtLeast(0L))
            json.put("streamUrl", streamUrl)
            json.put("track", track.toCommandJson())
            audio?.toCommandJson()?.let { json.put("audio", it) }
        }
        is EchoRemoteCommand.QueueReplaceRemote -> {
            json.put("command", "queueReplaceRemote")
            json.put("positionMs", positionMs.coerceAtLeast(0L))
            startIndex?.let { json.put("startIndex", it) }
            json.put("target", "pc")
            json.put("startTrackId", startTrackId)
            json.put("items", JSONArray().also { array ->
                items.forEach { item -> array.put(item.toCommandJson()) }
            })
        }
    }
    return json
}

internal fun EchoRemoteCommand.toV2PlaybackAction(endpoint: EchoRemoteEndpoint): JSONObject? {
    if (!endpoint.supportsV2Events) return null
    val action = JSONObject()
    when (this) {
        is EchoRemoteCommand.SetPlaybackOrder -> action.put("action", "setPlaybackOrder").put("mode", mode.wireValue)
        is EchoRemoteCommand.PlayQueueItem -> {
            if (!endpoint.usesGpuiCompanion) return null
            action.put("action", "playQueueItem").put("queueId", queueId)
        }
        is EchoRemoteCommand.RemoveQueueItem -> action.put("action", "removeQueueItem").put("queueId", queueId)
        is EchoRemoteCommand.SetPlaybackRate -> action.put("action", "setPlaybackRate").put("rate", rate.coerceIn(0.5f, 2f))
        is EchoRemoteCommand.SeekTo -> {
            if (!endpoint.usesGpuiCompanion || playbackId == null) return null
            action.put("action", "seek").put("positionMs", positionMs).put("playbackId", playbackId)
        }
        else -> return null
    }
    return action.put("requestId", java.util.UUID.randomUUID().toString())
}

private fun EchoRemoteTrack.toCommandJson(): JSONObject = JSONObject()
    .put("id", id.orEmpty())
    .put("title", title)
    .put("artist", artist)
    .put("album", album.orEmpty())
    .put("durationMs", durationMs)
    .putOpt("artworkUrl", artworkUrl)
    .putOpt("sourceRange", sourceRange?.toJson())

private fun EchoRemoteStreamItem.toCommandJson(): JSONObject = JSONObject()
    .put("id", id)
    .put("streamUrl", streamUrl)
    .put("title", title)
    .put("artist", artist)
    .put("album", album.orEmpty())
    .put("durationMs", durationMs)
    .putOpt("artworkUrl", artworkUrl)
    .also { json -> audio?.toCommandJson()?.let { json.put("audio", it) } }
    .putOpt("sourceRange", sourceRange?.toJson())

private fun EchoRemoteAudioFormat.toCommandJson(): JSONObject {
    val json = JSONObject()
    codec?.takeIf { it.isNotBlank() }?.let { json.put("codec", it) }
    mimeType?.takeIf { it.isNotBlank() }?.let { json.put("mimeType", it) }
    sampleRateHz?.takeIf { it > 0 }?.let { json.put("sampleRateHz", it) }
    bitDepth?.takeIf { it > 0 }?.let { json.put("bitDepth", it) }
    channelCount?.takeIf { it > 0 }?.let { json.put("channelCount", it) }
    lossless?.let { json.put("lossless", it) }
    return json
}
