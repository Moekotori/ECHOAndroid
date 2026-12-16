package app.echo.platform.tile

import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.platform.EchoPlaybackOutput
import app.echo.platform.R
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

@UnstableApi
class EchoUsbExclusiveTileService : TileService() {
    private var updates: Job? = null

    override fun onStartListening() {
        super.onStartListening()
        updates?.cancel()
        updates = EchoPlaybackProcessRuntime.scope.launch {
            EchoPlaybackOutput.observeExclusive(applicationContext).collect(::refresh)
        }
    }

    override fun onStopListening() {
        updates?.cancel()
        updates = null
        super.onStopListening()
    }

    override fun onClick() {
        unlockAndRun {
            val enabled = EchoPlaybackOutput.toggleExclusive(applicationContext)
            if (updates == null) refresh(enabled)
        }
    }

    private fun refresh(exclusive: Boolean) {
        val tile = qsTile ?: return
        tile.state = if (exclusive) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= 29) {
            tile.subtitle = getString(if (exclusive) R.string.echo_tile_on else R.string.echo_tile_usb_system)
        }
        tile.updateTile()
    }
}
