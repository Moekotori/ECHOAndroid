package app.echo.android.model.connect

sealed interface EchoRemoteCommand {
    data object PlayPause : EchoRemoteCommand
    data object Next : EchoRemoteCommand
    data object Previous : EchoRemoteCommand
    data object Stop : EchoRemoteCommand
    data class SeekTo(val positionMs: Long, val playbackId: String? = null) : EchoRemoteCommand
    data class SetVolume(val volume: Float) : EchoRemoteCommand
    data class SetPlaybackOrder(val mode: EchoRemotePlaybackOrder) : EchoRemoteCommand
    data class PlayQueueItem(val queueId: String) : EchoRemoteCommand
    data class RemoveQueueItem(val queueId: String) : EchoRemoteCommand
    data class SetPlaybackRate(val rate: Float) : EchoRemoteCommand
    data class QueueMove(val queueId: String, val toIndex: Int, val expectedRevision: Long) : EchoRemoteCommand
    data class PlayTrackOnPc(val trackId: String) : EchoRemoteCommand
    data class HandoffToPc(val trackId: String, val positionMs: Long) : EchoRemoteCommand
    data class QueueReplace(
        val trackIds: List<String>,
        val startTrackId: String,
        val startIndex: Int? = null,
        val positionMs: Long? = null,
    ) : EchoRemoteCommand
    data class PlayRemoteStream(
        val streamUrl: String,
        val positionMs: Long,
        val track: EchoRemoteTrack,
        val audio: EchoRemoteAudioFormat? = null,
    ) : EchoRemoteCommand
    data class QueueReplaceRemote(
        val items: List<EchoRemoteStreamItem>,
        val startTrackId: String,
        val positionMs: Long = 0L,
        val startIndex: Int? = null,
    ) : EchoRemoteCommand
}
