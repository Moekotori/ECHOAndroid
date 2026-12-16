package app.echo.platform.tile

import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.playback.EchoSleepTimerMode
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoSleepTimerTilePolicy
import app.echo.android.playback.EchoSleepTimerTileStep
import app.echo.platform.EchoSleepTimer
import app.echo.platform.R
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

@UnstableApi
class EchoSleepTimerTileService : TileService() {
    private val runtime = EchoPlaybackProcessRuntime
    private var updates: Job? = null

    override fun onStartListening() {
        super.onStartListening()
        observeTimer()
    }

    override fun onStopListening() {
        updates?.cancel()
        updates = null
        super.onStopListening()
    }

    override fun onClick() {
        val minutes = when (EchoSleepTimerTilePolicy.next(runtime.sleepTimerMode, runtime.sleepTimerRequestedMinutes)) {
            EchoSleepTimerTileStep.Minutes15 -> 15
            EchoSleepTimerTileStep.Minutes30 -> 30
            EchoSleepTimerTileStep.Minutes60 -> 60
            EchoSleepTimerTileStep.EndOfTrack -> -1
            EchoSleepTimerTileStep.Off -> 0
        }
        val player = runtime.enginePolicyOrNull()?.boundPlayer()
        if (!EchoSleepTimer.set(minutes, player)) EchoSleepTimer.set(0, player)
        if (updates == null) refresh(runtime.sleepTimerMode, runtime.sleepTimerRemainingMs())
    }

    private fun observeTimer() {
        updates?.cancel()
        updates = runtime.scope.launch {
            EchoSleepTimer.changes.collectLatest { mode ->
                var remaining = runtime.sleepTimerRemainingMs()
                refresh(mode, remaining)
                while (mode == EchoSleepTimerMode.Timed && remaining > 0) {
                    // Refresh at the next displayed minute while Quick Settings is visible.
                    delay((remaining - 1) % MinuteMs + 1)
                    remaining = runtime.sleepTimerRemainingMs()
                    refresh(mode, remaining)
                }
            }
        }
    }

    private fun refresh(mode: EchoSleepTimerMode, remaining: Long) {
        val tile = qsTile ?: return
        tile.state = if (mode == EchoSleepTimerMode.Off) Tile.STATE_INACTIVE else Tile.STATE_ACTIVE
        if (Build.VERSION.SDK_INT >= 29) {
            tile.subtitle = when (mode) {
                EchoSleepTimerMode.Off -> getString(R.string.echo_tile_off)
                EchoSleepTimerMode.EndOfTrack -> getString(R.string.echo_tile_sleep_end)
                EchoSleepTimerMode.Timed -> getString(R.string.echo_tile_sleep_remaining,
                    ((remaining + MinuteMs - 1) / MinuteMs).toInt())
            }
        }
        tile.updateTile()
    }

    private companion object {
        const val MinuteMs = 60_000L
    }
}
