package app.echo.android.model.connect

data class EchoRemotePlaybackSnapshot(
    val state: EchoRemotePlaybackState = EchoRemotePlaybackState.Idle,
    val track: EchoRemoteTrack? = null,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val volume: Float = 1f,
    val outputMode: String = "system",
    val updatedAtEpochMs: Long = 0L,
    val queue: EchoRemotePlaybackQueue = EchoRemotePlaybackQueue(),
    val volumeControlEnabled: Boolean = true,
    val volumeLockedReason: String? = null,
    // Absent on older PCs: do not claim a mode or offer unsupported controls.
    val playbackOrder: EchoRemotePlaybackOrder? = null,
    val supportsAtomicPhoneQueue: Boolean = false,
    val supportsSourceRanges: Boolean = false,
    val queueIdentityAvailable: Boolean = false,
    val playbackId: String? = null,
    val playbackRate: Float = 1f,
    val playlistRevision: Long? = null,
    val playbackEpoch: String? = null,
)
