package app.echo.platform

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRouting
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import androidx.media3.common.util.UnstableApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** A finite stereo test signal on Android's current media output. */
@UnstableApi
internal class EchoChannelTestTone(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "app.echo.platform/channel-test")
    private val audio = context.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        .build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(attributes)
        .setOnAudioFocusChangeListener({ if (it < 0) interrupt() }, main)
        .build()
    private var track: AudioTrack? = null
    private var hasFocus = false
    private var routeId: Int? = null
    private val end = Runnable { stop() }
    private val routeListener = AudioRouting.OnRoutingChangedListener { route ->
        if (route === track) {
            val next = route.routedDevice?.id
            if (routeId != null && next != routeId) interrupt() else routeId = next
        }
    }

    init { channel.setMethodCallHandler(this) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "play" -> play(call)
                "gain" -> track?.let { setGains(it, call) }
                "stop" -> stop()
                else -> {
                    result.notImplemented()
                    return
                }
            }
            result.success(null)
        } catch (error: Exception) {
            stop()
            result.error("CHANNEL_TEST", error.message, null)
        }
    }

    private fun play(call: MethodCall) {
        stop()
        check(!EchoPlaybackOutput.get(context).exclusive)
        val rate = requireNotNull(call.argument<Int>("rate"))
        val durationMs = requireNotNull(call.argument<Int>("durationMs"))
        val pcm = requireNotNull(call.argument<ByteArray>("samples"))
        require(rate == 48_000 && durationMs in setOf(2_000, 15_000))
        require(pcm.size == rate)
        val mono = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val frames = mono.remaining()
        val stereo = ShortArray(frames * 2)
        for (frame in 0 until frames) {
            val sample = mono.get().toInt().coerceIn(-2048, 2048).toShort()
            stereo[frame * 2] = sample
            stereo[frame * 2 + 1] = sample
        }
        hasFocus = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        check(hasFocus)
        val player = AudioTrack.Builder()
            .setAudioAttributes(attributes)
            .setAudioFormat(AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(rate)
                .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                .build())
            .setBufferSizeInBytes(stereo.size * 2)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()
        track = player
        check(player.write(stereo, 0, stereo.size) == stereo.size)
        check(player.setLoopPoints(0, frames, durationMs * rate / (1000 * frames) - 1) == AudioTrack.SUCCESS)
        setGains(player, call)
        player.addOnRoutingChangedListener(routeListener, main)
        player.play()
        routeId = player.routedDevice?.id
        main.postDelayed(end, durationMs.toLong())
    }

    @Suppress("DEPRECATION") // AudioTrack.setVolume applies a single gain to both channels.
    private fun setGains(player: AudioTrack, call: MethodCall) {
        val left = requireNotNull(call.argument<Number>("left")).toFloat()
        val right = requireNotNull(call.argument<Number>("right")).toFloat()
        require(left in 0f..1f && right in 0f..1f)
        check(player.setStereoVolume(left, right) == AudioTrack.SUCCESS)
    }

    private fun interrupt() {
        val wasPlaying = track != null
        stop()
        if (wasPlaying) channel.invokeMethod("interrupted", null)
    }

    fun stop() {
        main.removeCallbacks(end)
        val player = track
        track = null
        routeId = null
        if (player != null) {
            player.removeOnRoutingChangedListener(routeListener)
            player.release()
        }
        if (hasFocus) {
            hasFocus = false
            audio.abandonAudioFocusRequest(focus)
        }
    }

    fun close() {
        stop()
        channel.setMethodCallHandler(null)
    }
}
