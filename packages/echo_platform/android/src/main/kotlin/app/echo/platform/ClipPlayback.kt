package app.echo.platform

import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import app.echo.android.playback.queueContext
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** Runs on the controller looper. A replacement, even of the same song, cancels this request. */
@UnstableApi
internal suspend fun MediaController.awaitClipReady(entryId: String) {
    val ready = CompletableDeferred<Boolean>()
    fun checkState() {
        when {
            !isConnected || playerError != null || playWhenReady ||
                currentMediaItem?.queueContext()?.entryId != entryId -> ready.complete(false)
            playbackState == Player.STATE_READY && duration > 0 -> ready.complete(true)
        }
    }
    val listener = object : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) = checkState()
    }
    addListener(listener)
    try {
        checkState()
        if (withTimeoutOrNull(8_000) { ready.await() } != true) {
            throw LibraryFailure("abLoopInvalid", "The selected range is unavailable")
        }
    } finally {
        removeListener(listener)
    }
}
