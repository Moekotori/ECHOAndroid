package app.echo.platform

import android.content.Context
import android.net.Uri
import android.widget.Toast
import app.echo.android.data.EchoSavedPlaybackSession
import app.echo.android.data.EchoSettingsStore
import app.echo.android.playback.EchoPlaybackSessionSnapshot
import app.echo.android.playback.EchoPlaybackSessionStore
import app.echo.android.playback.withoutHiddenTracks
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal const val PLUGIN_SOURCE_MEDIA_ID_PREFIX = "plugin-source:"
internal const val INCOMING_AUDIO_ID_PREFIX = "incoming:"

internal suspend fun EchoPlaybackSessionSnapshot.unreadableIncomingIds(
    alreadyRemoved: Set<String>,
    canRead: (String) -> Boolean,
): Set<String> {
    val probes = mutableMapOf<String, Boolean>()
    val job = currentCoroutineContext()
    return buildSet {
        for (track in queue) {
            job.ensureActive()
            if (!track.id.startsWith(INCOMING_AUDIO_ID_PREFIX) || track.id in alreadyRemoved) continue
            if (!probes.getOrPut(track.uri) { canRead(track.uri) }) add(track.id)
        }
    }
}

internal class LocalPlaybackSessionStore(
    private val context: Context,
    private val library: LocalLibrary,
    private val settings: EchoSettingsStore,
    private val hiddenIds: suspend (List<String>) -> Set<String>,
) : EchoPlaybackSessionStore {
    private val access = Mutex()

    override fun libraryPageLoader(cursor: String) = LibraryQueuePages.restore(library, cursor)?.let { it::load }

    override suspend fun load(): EchoPlaybackSessionSnapshot? = access.withLock {
        val saved = settings.getSavedPlaybackSession() ?: return@withLock null
        val snapshot = EchoPlaybackSessionSnapshot(
            queue = saved.queue,
            libraryQueue = saved.libraryQueue,
            currentIndex = saved.currentIndex,
            positionMs = if (context.getSharedPreferences("echo_mobile_playback", Context.MODE_PRIVATE)
                .getBoolean("restartTrackOnLaunch", false)) 0L else saved.positionMs,
            playWhenReady = saved.playWhenReady,
            shuffleEnabled = saved.shuffleEnabled,
            repeatMode = saved.repeatMode,
            playbackSpeed = saved.playbackSpeed,
            playbackPitch = saved.playbackPitch,
            shuffleOrder = saved.shuffleOrder,
            shuffleResume = saved.shuffleResume,
        )
        val ids = saved.queue.map { it.id }
        val excluded = hiddenIds(ids) + ids.filter { it.startsWith(PLUGIN_SOURCE_MEDIA_ID_PREFIX) }
        val expired = withContext(Dispatchers.IO) {
            snapshot.unreadableIncomingIds(excluded, ::canReadIncomingAudio)
        }
        val restored = snapshot.withoutHiddenTracks(excluded + expired)
        if (expired.isNotEmpty()) {
            try {
                persist(restored)
            } catch (_: IOException) {
                // The filtered queue can still be restored when the settings write fails.
            }
            withContext(Dispatchers.Main.immediate) {
                Toast.makeText(context, R.string.echo_shared_audio_restore_skipped, Toast.LENGTH_LONG).show()
            }
        }
        restored
    }

    /** A transient grant might still be valid in this process; check actual read access. */
    private fun canReadIncomingAudio(source: String): Boolean = try {
        val uri = Uri.parse(app.echo.android.model.library.CueSheetPolicy.playbackUri(source))
        when (uri.scheme) {
            "content" -> context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
            "file" -> uri.path?.let(::File)?.let { it.isFile && it.canRead() } ?: false
            else -> false
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        false
    }

    override suspend fun save(snapshot: EchoPlaybackSessionSnapshot?) = access.withLock {
        // Resolved plugin URLs may expire or contain tokens. Keep them in the live queue only.
        val persistent = snapshot?.withoutHiddenTracks(
            snapshot.queue.mapNotNull { it.id.takeIf { id -> id.startsWith(PLUGIN_SOURCE_MEDIA_ID_PREFIX) } }.toSet(),
        )
        persist(persistent)
    }

    private suspend fun persist(snapshot: EchoPlaybackSessionSnapshot?) {
        settings.savePlaybackSession(snapshot?.let {
            EchoSavedPlaybackSession(
                queue = it.queue,
                libraryQueue = it.libraryQueue,
                currentIndex = it.currentIndex,
                positionMs = it.positionMs,
                playWhenReady = it.playWhenReady,
                shuffleEnabled = it.shuffleEnabled,
                repeatMode = it.repeatMode,
                playbackSpeed = it.playbackSpeed,
                playbackPitch = it.playbackPitch,
                shuffleOrder = it.shuffleOrder,
                shuffleResume = it.shuffleResume,
            )
        })
    }
}
