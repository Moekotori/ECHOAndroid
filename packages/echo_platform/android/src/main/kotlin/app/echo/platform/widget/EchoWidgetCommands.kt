package app.echo.platform.widget

import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import app.echo.android.playback.EchoPlaybackService
import app.echo.android.playback.PlaybackSessionPolicy
import app.echo.platform.EchoPlaybackOutput
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.Executor
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal sealed interface EchoWidgetCommand {
    data object Toggle : EchoWidgetCommand
    data object Next : EchoWidgetCommand
    data object Previous : EchoWidgetCommand
    data object Repeat : EchoWidgetCommand
    data class PlayAt(val index: Int) : EchoWidgetCommand
}

/**
 * Sends one widget command to this phone's media session, following ECHOAndroid's widget controller:
 * one controller at a time, all waiting bounded to 8 seconds. Playback may first be restored from the
 * saved session, so play waits until the player actually reports playing.
 */
@UnstableApi
internal object EchoWidgetCommands {
    private val mutex = Mutex()

    suspend fun execute(context: Context, command: EchoWidgetCommand): Boolean = try {
        withTimeoutOrNull(8_000) {
            mutex.withLock {
                withContext(Dispatchers.Main.immediate) {
                    val controller = connect(context.applicationContext)
                    try {
                        run(controller, command)
                    } finally {
                        controller.release()
                    }
                }
            }
        } ?: false
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        false
    }

    private suspend fun run(controller: MediaController, command: EchoWidgetCommand): Boolean {
        when (command) {
            EchoWidgetCommand.Toggle -> {
                if (controller.playWhenReady) {
                    controller.pause()
                    return true
                }
                play(controller)
                return awaitPlayer(controller, playing = true)
            }
            EchoWidgetCommand.Next, EchoWidgetCommand.Previous -> {
                if (!awaitPlayer(controller, playing = false)) return false
                if (command == EchoWidgetCommand.Next) {
                    if (!controller.hasNextMediaItem()) return false
                    controller.seekToNextMediaItem()
                } else controller.seekToPrevious()
                if (PlaybackSessionPolicy.shouldPrepareAfterExternalSkip(controller.playerError != null,
                        controller.playbackState == Player.STATE_IDLE, controller.mediaItemCount)) controller.prepare()
            }
            EchoWidgetCommand.Repeat -> {
                if (!awaitPlayer(controller, playing = false)) return false
                controller.repeatMode = when (controller.repeatMode) {
                    Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                    Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                    else -> Player.REPEAT_MODE_OFF
                }
            }
            is EchoWidgetCommand.PlayAt -> {
                if (!awaitPlayer(controller, playing = false)) return false
                if (command.index !in 0 until controller.mediaItemCount) return false
                controller.seekTo(command.index, 0)
                play(controller)
            }
        }
        return true
    }

    private fun play(controller: MediaController) {
        if (PlaybackSessionPolicy.shouldPrepareBeforePlay(controller.playerError != null,
                controller.playbackState == Player.STATE_IDLE)) controller.prepare()
        controller.play()
    }

    private suspend fun connect(context: Context): MediaController = suspendCancellableCoroutine { continuation ->
        EchoPlaybackOutput.get(context)
        val main = Handler(Looper.getMainLooper())
        val executor = Executor { main.post(it) }
        val future = MediaController.Builder(context,
            SessionToken(context, ComponentName(context, EchoPlaybackService::class.java))).buildAsync()
        continuation.invokeOnCancellation { executor.execute { MediaController.releaseFuture(future) } }
        future.addListener({
            try {
                continuation.resume(future.get()) { _, controller, _ -> executor.execute { controller.release() } }
            } catch (error: Exception) {
                if (continuation.isActive) continuation.resumeWithException(error)
            }
        }, executor)
    }

    private suspend fun awaitPlayer(controller: MediaController, playing: Boolean): Boolean {
        fun ready(player: Player) = player.mediaItemCount > 0 && (!playing || player.isPlaying)
        if (ready(controller)) return true
        if (controller.playerError != null) return false
        return suspendCancellableCoroutine { continuation ->
            val listener = object : Player.Listener {
                override fun onEvents(player: Player, events: Player.Events) {
                    if (ready(player) || player.playerError != null) {
                        player.removeListener(this)
                        if (continuation.isActive) continuation.resume(ready(player) && player.playerError == null)
                    }
                }
            }
            controller.addListener(listener)
            continuation.invokeOnCancellation { controller.removeListener(listener) }
        }
    }
}
