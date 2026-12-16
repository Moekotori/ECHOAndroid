package app.echo.platform

import android.content.Context
import android.os.Build
import androidx.media3.common.util.UnstableApi
import app.echo.android.connect.EchoWifiTransferAddresses
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoRoomPcmTap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@UnstableApi
internal class EchoListeningHostChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
) : EventChannel.StreamHandler, AutoCloseable {
    private val methods = MethodChannel(messenger, "app.echo.platform/listening-host")
    private val events = EventChannel(messenger, "app.echo.platform/listening-host/state")
    private val commands = Mutex()
    private var room: LanListeningHost? = null
    private var engine: ListeningHostAudio? = null
    private var subscription: Job? = null
    private var sink: EventChannel.EventSink? = null
    private var error: String? = null
    val active: Boolean get() = room != null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            if (call.method !in setOf("start", "stop")) { result.notImplemented(); return@setMethodCallHandler }
            scope.launch {
                try {
                    commands.withLock {
                        if (call.method == "start" && room == null) {
                            start(call.argument<String>("roomName").orEmpty())
                        } else if (call.method == "stop") {
                            stop()
                        }
                    }
                    result.success(null)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (failure: LibraryFailure) {
                    result.error(failure.code, failure.message, null)
                } catch (_: Exception) {
                    result.error("listenHostFailed", "Could not open a listening room", null)
                }
            }
        }
    }

    private suspend fun start(name: String) {
        if (Build.VERSION.SDK_INT < 29) throw LibraryFailure("listenHostOpus", "Opus encoding is unavailable")
        if (EchoPlaybackOutput.get(context).exclusive)
            throw LibraryFailure("listenHostUsb", "Switch to system audio before hosting")
        val label = name.trim().take(48).ifBlank { "ECHO" }
        error = null
        val target = withContext(Dispatchers.IO) {
            val host = EchoWifiTransferAddresses.ipv4(context)
                ?: throw LibraryFailure("listenHostNetwork", "A local network is required")
            LanListeningHost(host, label, label) { scope.launch { emit() } }
        }
        try {
            val audio = ListeningHostAudio(target) {
                scope.launch {
                    if (room === target) {
                        error = "listenHostOpus"
                        stop()
                    }
                }
            }
            room = target
            engine = audio
            EchoRoomPcmTap.sink = audio
            subscription = scope.launch {
                var previous: List<Any?>? = null
                var epoch = 0L
                EchoPlaybackProcessRuntime.surface.collect { surface ->
                    if (room !== target) return@collect
                    if (EchoPlaybackOutput.get(context).exclusive) {
                        error = "listenHostUsb"
                        scope.launch { if (room === target) stop() }
                        return@collect
                    }
                    val active = surface.hasTrack && surface.isPlaying
                    val state = if (active) "playing" else if (surface.hasTrack) "paused" else "stopped"
                    val fields = listOf(surface.listen?.occurrence, active, surface.mediaId, surface.title, surface.artist, surface.album)
                    if (fields == previous) return@collect
                    previous = fields
                    if (active) epoch++
                    audio.epoch = 0
                    target.programme(state, epoch, surface.title, surface.artist, surface.album.orEmpty())
                    audio.epoch = if (active) epoch else 0
                }
            }
            emit()
        } catch (error: Exception) {
            target.close()
            throw error
        }
    }

    private fun stop() {
        subscription?.cancel()
        subscription = null
        val audio = engine
        engine = null
        if (EchoRoomPcmTap.sink === audio) EchoRoomPcmTap.sink = null
        audio?.close()
        val active = room
        room = null
        active?.close()
        emit()
    }

    private fun emit() {
        val active = room
        sink?.success(mapOf("active" to (active != null), "invite" to active?.invite,
            "count" to (active?.count ?: 0), "error" to error))
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        emit()
    }

    override fun onCancel(arguments: Any?) { sink = null }

    override fun close() {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
        stop()
    }
}
