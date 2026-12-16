package app.echo.platform

import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.radio.EchoRadioStation
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoPlaybackRuntimeOptionsStore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine

@UnstableApi
internal object EchoSleepTimer {
    private val runtime = EchoPlaybackProcessRuntime
    private val deadlineChanges = MutableStateFlow<Long?>(null)
    val changes = combine(runtime.sleepTimerModes, deadlineChanges) { mode, _ -> mode }

    /** Returns false when the current source cannot stop at the end of a track. */
    fun set(minutes: Int, player: Player?): Boolean {
        require(minutes in -1..180)
        when (minutes) {
            -1 -> {
                val item = player?.currentMediaItem ?: return false
                if (player.isCurrentMediaItemLive || EchoRadioStation.isRadio(item.mediaId) ||
                    player.playbackState == Player.STATE_ENDED
                ) return false
                runtime.setSleepTimerEndOfTrack()
            }
            0 -> runtime.cancelSleepTimer()
            else -> {
                // Timed presets pause at the deadline, even when the legacy preference says otherwise.
                val options = EchoPlaybackRuntimeOptionsStore.options.value
                EchoPlaybackRuntimeOptionsStore.setListeningOptions(
                    policy = options.audioInterruptionPolicy,
                    finishTrack = false,
                    stopOnTaskRemoved = options.stopOnTaskRemoved,
                    audioFocusEnabled = options.audioFocusEnabled,
                )
                runtime.setSleepTimerMinutes(minutes)
            }
        }
        runtime.enginePolicyOrNull()?.applyReplayGain()
        deadlineChanges.value = runtime.sleepTimerEndTimeEpochMs
        return true
    }
}
