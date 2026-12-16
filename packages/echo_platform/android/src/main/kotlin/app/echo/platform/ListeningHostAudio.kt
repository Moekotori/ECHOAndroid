package app.echo.platform

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaFormat
import androidx.media3.common.C
import app.echo.android.playback.EchoRoomPcmTap
import java.io.Closeable
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/** Resamples room PCM off the renderer thread and sends standard 20 ms stereo Opus packets. */
internal class ListeningHostAudio(private val room: LanListeningHost, private val failed: () -> Unit) :
    EchoRoomPcmTap.Sink, Closeable {
    private class Block {
        val bytes = ByteArray(8192)
        var used = 0
        var rate = 0
        var channels = 0
        var encoding = 0
        var epoch = 0L
        var order = ByteOrder.LITTLE_ENDIAN
    }

    @Volatile private var closed = false
    @Volatile var epoch: Long = 0
    private val pool = ArrayBlockingQueue<Block>(8).apply { repeat(8) { add(Block()) } }
    private val pcm = ArrayBlockingQueue<Block>(8)
    private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
    private val thread: Thread

    init {
        try {
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 48_000, 2).apply {
                setInteger(MediaFormat.KEY_BIT_RATE, 256_000)
                setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            }
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
        } catch (error: Exception) {
            codec.release()
            throw error
        }
        thread = Thread(::encode, "echo-listen-opus").apply { isDaemon = true; start() }
    }

    override fun offer(input: ByteBuffer, sampleRate: Int, channels: Int, encoding: Int) {
        val active = epoch
        if (closed || active <= 0 || sampleRate <= 0 || channels !in 1..2 ||
            input.remaining() > 8192) return
        val block = pool.poll() ?: return
        block.used = input.remaining()
        block.rate = sampleRate
        block.channels = channels
        block.encoding = encoding
        block.epoch = active
        block.order = input.order()
        val position = input.position()
        input.get(block.bytes, 0, block.used)
        input.position(position)
        if (!pcm.offer(block)) pool.offer(block)
    }

    private fun encode() {
        val frame = ByteBuffer.allocate(3_840).order(ByteOrder.LITTLE_ENDIAN)
        val info = MediaCodec.BufferInfo()
        var sequence = 0
        var inputFrames = 0L
        var clock = 0
        var playingEpoch = 0L
        var previousRate = 0
        var discardThroughUs = -1L
        fun drain() {
            while (true) {
                val outlet = codec.dequeueOutputBuffer(info, 0)
                if (outlet < 0) return
                try {
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 &&
                        info.presentationTimeUs > discardThroughUs && info.size in 1..1275 &&
                        playingEpoch == epoch
                    ) {
                        val buffer = codec.getOutputBuffer(outlet) ?: continue
                        val packet = ByteBuffer.allocate(36 + info.size).order(ByteOrder.LITTLE_ENDIAN)
                        packet.put(byteArrayOf(69, 76, 84, 65, 1, 0))
                        packet.putShort(36).putLong(playingEpoch).putInt(sequence++)
                        packet.putLong(info.presentationTimeUs / 1_000L).putInt(48_000)
                        packet.putShort(info.size.toShort()).put(2).put(20)
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        packet.put(buffer)
                        room.audio(packet.array())
                    }
                } finally { codec.releaseOutputBuffer(outlet, false) }
            }
        }
        try {
            while (!closed && !Thread.currentThread().isInterrupted) {
                val block = pcm.poll(30, TimeUnit.MILLISECONDS)
                if (block == null) { drain(); continue }
                try {
                    if (block.epoch != epoch) continue
                    if (playingEpoch != block.epoch || previousRate != block.rate) {
                        discardThroughUs = inputFrames * 20_000L - 1
                        playingEpoch = block.epoch
                        previousRate = block.rate
                        sequence = 0
                        clock = 0
                        frame.clear()
                    }
                    val bytes = ByteBuffer.wrap(block.bytes, 0, block.used).order(block.order)
                    while (bytes.hasRemaining() && playingEpoch == epoch && !closed) {
                        val left = sample(bytes, block.encoding)
                        val right = if (block.channels == 2) sample(bytes, block.encoding) else left
                        clock += 48_000
                        while (clock >= block.rate) {
                            frame.putShort(left).putShort(right)
                            clock -= block.rate
                            if (frame.hasRemaining()) continue
                            val inlet = codec.dequeueInputBuffer(5_000)
                            if (inlet >= 0) {
                                val input = checkNotNull(codec.getInputBuffer(inlet))
                                input.clear()
                                frame.flip()
                                input.put(frame)
                                codec.queueInputBuffer(inlet, 0, 3_840, inputFrames++ * 20_000L, 0)
                            }
                            frame.clear()
                            drain()
                        }
                    }
                } finally { pool.offer(block) }
            }
        } catch (_: InterruptedException) {
        } catch (_: Exception) {
            if (!closed) failed()
        } finally {
            runCatching { codec.stop() }
            codec.release()
        }
    }

    private fun sample(bytes: ByteBuffer, encoding: Int): Short = when (encoding) {
        C.ENCODING_PCM_16BIT, C.ENCODING_PCM_16BIT_BIG_ENDIAN -> bytes.short
        C.ENCODING_PCM_24BIT, C.ENCODING_PCM_24BIT_BIG_ENDIAN -> {
            val a = bytes.get().toInt() and 0xff
            val b = bytes.get().toInt() and 0xff
            val c = bytes.get().toInt() and 0xff
            (if (bytes.order() == ByteOrder.BIG_ENDIAN) (a shl 8) or b else (c shl 8) or b).toShort()
        }
        C.ENCODING_PCM_32BIT, C.ENCODING_PCM_32BIT_BIG_ENDIAN -> (bytes.int shr 16).toShort()
        C.ENCODING_PCM_FLOAT -> (bytes.float.coerceIn(-1f, 1f) * 32767f).toInt().toShort()
        else -> error("Unsupported room PCM")
    }

    override fun close() {
        closed = true
        epoch = 0
        thread.interrupt()
    }
}
