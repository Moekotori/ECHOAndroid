package app.echo.platform

import android.os.SystemClock
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.EchoSharedLocalLibrary
import app.echo.android.data.ListeningHistoryListen
import app.echo.android.data.ListeningHistoryPolicy
import app.echo.android.data.ListeningHistoryRepository
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoPlaybackSurfaceSnapshot
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

internal data class ListenProgress(val changed: Boolean, val heard: Long, val startedAt: Long?)

/** A seek changes position, while a replay changes occurrence even when both media IDs are equal. */
internal fun EchoPlaybackSurfaceSnapshot.listenProgress(
    next: EchoPlaybackSurfaceSnapshot, heard: Long, elapsed: Long,
): ListenProgress {
    val changed = mediaId != next.mediaId || listen?.occurrence != next.listen?.occurrence
    val sample = if (changed) next.finishedListen?.takeIf { it.occurrence == listen?.occurrence } else next.listen
    val actual = sample?.takeIf { it.startedAtEpochSeconds > 0L }
    val fallback = heard + if (isPlaying) elapsed.coerceIn(0L, 6_000L) else 0L
    return ListenProgress(changed, actual?.playedMs ?: fallback,
        actual?.takeIf { listen?.startedAtEpochSeconds == 0L }?.startedAtEpochSeconds?.times(1000))
}

/** Records actual listening time from the same native player used in the background. */
internal class LocalListeningRecorder(
    private val local: EchoSharedLocalLibrary,
    private val history: ListeningHistoryRepository,
    private val library: EchoLibraryRepository,
    private val cloud: MobileCloudLibrary,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var started = false

    fun start() {
        if (started) return
        started = true
        cloud.startReports()
        val states = Channel<Unit>(Channel.CONFLATED)
        scope.launch { EchoPlaybackProcessRuntime.surface.collect { states.trySend(Unit) } }
        scope.launch {
            EchoPlaybackProcessRuntime.surface.map { it.isPlaying }.distinctUntilChanged().collectLatest { playing ->
                if (!playing) return@collectLatest
                while (true) {
                    delay(2_000)
                    states.trySend(Unit)
                }
            }
        }
        scope.launch {
            var last = EchoPlaybackProcessRuntime.surface.value
            var lastTick = SystemClock.elapsedRealtime()
            var startedAt = System.currentTimeMillis()
            var heard = 0L
            var saved = 0L
            var event = 0L
            var reportedPlaying = false
            for (ignored in states) {
                val next = EchoPlaybackProcessRuntime.surface.value
                val now = SystemClock.elapsedRealtime()
                val id = last.mediaId
                val navidrome = NavidromeMedia.from(last.playUri)
                val progress = last.listenProgress(next, heard, now - lastTick)
                heard = progress.heard
                if (event == 0L && saved == 0L) startedAt = progress.startedAt ?: startedAt
                try {
                    if (navidrome != null) {
                        if (last.isPlaying && !reportedPlaying) {
                            reportedPlaying = true
                            report(navidrome, false, last.title, startedAt)
                        }
                        if (event == 0L && ListeningHistoryPolicy.countsAsListen(last.durationMs, heard)) {
                            event = -1L
                            report(navidrome, true, last.title, startedAt)
                        }
                    } else if (id != null && event == 0L && ListeningHistoryPolicy.countsAsListen(last.durationMs, heard)) {
                        val row = local.track(id)
                        event = if (row == null) -1L else history.recordListen(ListeningHistoryListen(
                            row.id, row.title, row.artist, row.album, row.artworkUri, row.source,
                            last.durationMs, heard, startedAt,
                        )).also { if (it > 0) library.recordPlayback(id) }
                        saved = heard
                    } else if (event > 0 && heard > saved &&
                        (progress.changed || !next.isPlaying || heard - saved >= 10_000L)) {
                        history.updateListenedMs(event, heard)
                        saved = heard
                    }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    android.util.Log.w("EchoListeningHistory", "Could not save playback history", error)
                }
                if (progress.changed) {
                    startedAt = System.currentTimeMillis()
                    heard = 0
                    saved = 0
                    event = 0
                    reportedPlaying = false
                }
                last = next
                lastTick = now
            }
        }
    }

    private fun report(media: NavidromeMedia, submission: Boolean, title: String, startedAt: Long) {
        scope.launch(Dispatchers.IO) {
            try {
                cloud.reportNavidrome(media, submission, title, startedAt)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                // The library remains playable when the server cannot record a listen.
            }
        }
    }

}
