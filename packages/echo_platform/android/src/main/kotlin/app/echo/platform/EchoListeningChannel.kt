package app.echo.platform

import android.content.Context
import app.echo.android.listening.EchoListeningRuntime
import app.echo.android.model.listening.EchoListeningAudio
import app.echo.android.model.listening.EchoListeningConnection
import app.echo.android.model.listening.EchoListeningState
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

internal class EchoListeningChannel(
    context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    outputAllowed: () -> Boolean,
    private val pauseLocal: () -> Unit,
) : EventChannel.StreamHandler, MethodChannel.MethodCallHandler {
    private val runtime = EchoListeningRuntime(context).apply { this.outputAllowed = outputAllowed }
    private val room = runtime.controller
    private val calls = MethodChannel(messenger, "app.echo.platform/listening")
    private val events = EventChannel(messenger, "app.echo.platform/listening/state")
    private var sink: EventChannel.EventSink? = null
    private var command: Job? = null
    private val subscription: Job

    init {
        calls.setMethodCallHandler(this)
        events.setStreamHandler(this)
        subscription = scope.launch {
            var hearing = false
            room.state.collect { state ->
                val playing = state.audio in setOf(EchoListeningAudio.Buffering, EchoListeningAudio.Receiving)
                if (playing && !hearing) pauseLocal()
                hearing = playing
                sink?.success(state.message())
            }
        }
    }

    fun localPlaybackChanged(playing: Boolean) = room.noteLocalPlayback(playing)

    fun openLanInvite(value: String): Boolean {
        if (!value.startsWith("echo-listen:") || value.length !in 20..2048) return false
        val encoded = value.removePrefix("echo-listen:")
        val isLan = runCatching {
            val bytes = java.util.Base64.getUrlDecoder().decode(encoded)
            org.json.JSONObject(bytes.toString(Charsets.UTF_8)).optBoolean("lan")
        }.getOrDefault(false)
        if (!isLan) return false
        if (command?.isActive != true && room.state.value.connection == EchoListeningConnection.Offline) {
            command = scope.launch {
                try {
                    room.connect(value, "ECHO", null)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    // The listening page reports the connection state and permits retry.
                }
            }
        }
        return true
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        events.success(room.state.value.message())
    }

    override fun onCancel(arguments: Any?) { sink = null }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "disconnect") {
            command?.cancel()
            room.disconnect()
            result.success(null)
            return
        }
        if (command?.isActive == true) {
            result.error("busy", null, null)
            return
        }
        command = scope.launch {
            try {
                when (call.method) {
                    "connect" -> if (room.state.value.connection == EchoListeningConnection.Offline) {
                        val input = call.argument<String>("input").orEmpty()
                        if (isSteamSpace(input)) {
                            result.error("SteamSpace", null, null)
                            return@launch
                        }
                        room.connect(input, call.argument<String>("name").orEmpty(),
                            call.argument<String>("password"))
                    }
                    "refresh" -> room.refreshRooms()
                    "join" -> room.join(requireNotNull(call.argument<String>("id")), call.argument<String>("password"), null)
                    "dismissPassword" -> room.dismissPassword()
                    "leave" -> {
                        room.leave()
                        if (room.state.value.connection == EchoListeningConnection.Online) room.refreshRooms()
                    }
                    "resume" -> room.resumeAfterLocalPlayback()
                    "volume" -> room.setVolume(requireNotNull(call.argument<Double>("value")).toFloat())
                    else -> { result.notImplemented(); return@launch }
                }
                result.success(null)
            } catch (cancelled: CancellationException) {
                result.error("cancelled", null, null)
                throw cancelled
            } catch (_: Exception) {
                result.error("requestFailed", null, null)
            }
        }
    }

    fun close() {
        subscription.cancel()
        command?.cancel()
        calls.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
        runtime.close()
    }
}

private fun isSteamSpace(input: String): Boolean {
    if (input.trim() == "steam://shared-space") return true
    if (input.length > 2048 || !input.contains("echo-listen:")) return false
    return runCatching {
        val code = input.substringAfter("echo-listen:").takeWhile { !it.isWhitespace() }
        val bytes = java.util.Base64.getUrlDecoder().decode(code)
        org.json.JSONObject(String(bytes, Charsets.UTF_8)).optString("server") == "steam://shared-space"
    }.getOrDefault(false)
}

private fun EchoListeningState.message(): Map<String, Any?> = mapOf(
    "connection" to connection.name, "serverName" to serverName, "audio" to audio.name,
    "error" to error?.name, "volume" to volume.toDouble(), "yielded" to yieldedToLocal,
    "passwordRoomId" to passwordRoomId,
    "rooms" to rooms.map { mapOf("id" to it.id, "name" to it.name, "locked" to it.locked, "count" to it.memberCount, "capacity" to it.maxUsers) },
    "room" to room?.let {
        mapOf("id" to it.id, "name" to it.name, "title" to (it.track?.title?.takeIf(String::isNotBlank) ?: it.title),
            "artist" to it.track?.artist, "programme" to it.programme.name,
            "members" to it.members.map { member -> member.name })
    },
)

