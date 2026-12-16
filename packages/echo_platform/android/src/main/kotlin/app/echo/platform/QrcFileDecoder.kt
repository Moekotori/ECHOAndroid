package app.echo.platform

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.zip.InflaterInputStream

/**
 * QQ Music file decoding, ported from ECHO GPUI (61834078e943).
 * The cipher tables and transform are based on apoint123/qrc-decoder (MIT).
 * See third_party/qrc-decoder/LICENSE.
 */
internal object QrcFileDecoder {
    fun unpack(bytes: ByteArray, name: String, limit: Int): ByteArray {
        val payload = if (bytes.size >= header.size && header.indices.all { bytes[it] == header[it] }) {
            bytes.copyOfRange(header.size, bytes.size).apply {
                for (index in indices) {
                    val position = index + header.size
                    val maskPosition = if (position > 0x7fff) position % 0x7fff else position
                    this[index] = (this[index].toInt() xor mask[maskPosition and 127].toInt()).toByte()
                }
            }
        } else {
            if (!name.endsWith(".qrc", ignoreCase = true)) return bytes
            val hex = bytes.toString(Charsets.UTF_8).trim().removePrefix("\uFEFF").trim()
            if (hex.isEmpty() || hex.any { it !in '0'..'9' && it !in 'a'..'f' && it !in 'A'..'F' }) return bytes
            require(hex.length % 16 == 0) { "Invalid encrypted QRC" }
            hex.hexToByteArray()
        }
        require(payload.isNotEmpty() && payload.size % Long.SIZE_BYTES == 0) { "Invalid encrypted QRC" }
        val blocks = ByteBuffer.wrap(payload)
        while (blocks.hasRemaining()) {
            val position = blocks.position()
            var block = blocks.long
            for (keys in schedules) block = transform(block, keys)
            blocks.putLong(position, block)
        }
        return InflaterInputStream(payload.inputStream()).use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                require(count <= limit - output.size()) { "Decompressed QRC exceeds the lyrics limit" }
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }
    }

    private fun transform(block: Long, keys: LongArray): Long {
        val permuted = initial.apply(block)
        var left = (permuted ushr 32).toInt()
        var right = permuted.toInt()
        for (key in keys) {
            val expanded = expansion.apply(right.toLong()) xor key
            var substituted = 0
            for (box in 0 until 8) {
                val index = (expanded ushr (42 - box * 6)).toInt() and 63
                substituted = substituted or substitutions[box][index]
            }
            val next = left xor substituted
            left = right
            right = next
        }
        return inverse.apply((right.toLong() shl 32) or (left.toLong() and 0xffffffffL))
    }

    private fun keySchedule(key: String, decrypt: Boolean): LongArray {
        // QRC reads each half of the key in little-endian byte order.
        fun pick(rule: IntArray): Int {
            var result = 0
            for (position in rule) {
                val word = position / 32
                val byteInWord = (position % 32) / 8
                val byte = key[word * 4 + 3 - byteInWord].code
                result = (result shl 1) or ((byte ushr (7 - (position and 7))) and 1)
            }
            return result
        }
        fun rotate(value: Int, shift: Int) =
            ((value shl shift) or (value ushr (28 - shift))) and 0x0fffffff

        var c = pick(keyC)
        var d = pick(keyD)
        return LongArray(16).also { keys ->
            for ((index, shift) in shifts.withIndex()) {
                c = rotate(c, shift)
                d = rotate(d, shift)
                var subkey = 0L
                for (position in keyCompression) {
                    // The second half skips its highest bit in the QRC key schedule.
                    val bit = if (position < 28) c ushr (27 - position) else (d shl 4) ushr (58 - position)
                    subkey = (subkey shl 1) or (bit and 1).toLong()
                }
                keys[if (decrypt) 15 - index else index] = subkey
            }
        }
    }

    private fun permute(value: Long, bits: Int, rule: IntArray): Long {
        var result = 0L
        for (position in rule) {
            result = (result shl 1) or ((value ushr (bits - position)) and 1L)
        }
        return result
    }

    private class Permutation(bytes: Int, rule: IntArray) {
        private val tables = Array(bytes) { index ->
            LongArray(256) { value -> permute(value.toLong() shl (index * 8), bytes * 8, rule) }
        }

        fun apply(value: Long): Long {
            var result = 0L
            for (index in tables.indices) {
                result = result or tables[index][(value ushr (index * 8)).toInt() and 255]
            }
            return result
        }
    }

    private val keyC = intArrayOf(
        56, 48, 40, 32, 24, 16, 8, 0, 57, 49, 41, 33, 25, 17, 9, 1,
        58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35,
    )

    private val keyD = intArrayOf(
        62, 54, 46, 38, 30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5,
        60, 52, 44, 36, 28, 20, 12, 4, 27, 19, 11, 3,
    )

    private val keyCompression = intArrayOf(
        13, 16, 10, 23, 0, 4, 2, 27, 14, 5, 20, 9, 22, 18, 11, 3,
        25, 7, 15, 6, 26, 19, 12, 1, 40, 51, 30, 36, 46, 54, 29, 39,
        50, 44, 32, 47, 43, 48, 38, 55, 33, 52, 45, 41, 49, 35, 28, 31,
    )

    private val shifts = intArrayOf(
        1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1,
    )

    private val initial = Permutation(8, intArrayOf(
        34, 42, 50, 58, 2, 10, 18, 26, 36, 44, 52, 60, 4, 12, 20, 28,
        38, 46, 54, 62, 6, 14, 22, 30, 40, 48, 56, 64, 8, 16, 24, 32,
        33, 41, 49, 57, 1, 9, 17, 25, 35, 43, 51, 59, 3, 11, 19, 27,
        37, 45, 53, 61, 5, 13, 21, 29, 39, 47, 55, 63, 7, 15, 23, 31,
    ))

    private val inverse = Permutation(8, intArrayOf(
        37, 5, 45, 13, 53, 21, 61, 29, 38, 6, 46, 14, 54, 22, 62, 30,
        39, 7, 47, 15, 55, 23, 63, 31, 40, 8, 48, 16, 56, 24, 64, 32,
        33, 1, 41, 9, 49, 17, 57, 25, 34, 2, 42, 10, 50, 18, 58, 26,
        35, 3, 43, 11, 51, 19, 59, 27, 36, 4, 44, 12, 52, 20, 60, 28,
    ))

    private val expansion = Permutation(4, intArrayOf(
        32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9, 8, 9, 10, 11,
        12, 13, 12, 13, 14, 15, 16, 17, 16, 17, 18, 19, 20, 21, 20, 21,
        22, 23, 24, 25, 24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1,
    ))

    private val substitutions = arrayOf(
        intArrayOf(
            14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7,
            0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
            4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0,
            15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13,
        ),
        intArrayOf(
            15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10,
            3, 13, 4, 7, 15, 2, 8, 15, 12, 0, 1, 10, 6, 9, 11, 5,
            0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15,
            13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9,
        ),
        intArrayOf(
            10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8,
            13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
            13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7,
            1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12,
        ),
        intArrayOf(
            7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15,
            13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
            10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4,
            3, 15, 0, 6, 10, 10, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14,
        ),
        intArrayOf(
            2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9,
            14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
            4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14,
            11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3,
        ),
        intArrayOf(
            12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11,
            10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
            9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6,
            4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13,
        ),
        intArrayOf(
            4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1,
            13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
            1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2,
            6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12,
        ),
        intArrayOf(
            13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7,
            1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
            7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8,
            2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11,
        ),
    ).mapIndexed { box, values ->
        val rule = intArrayOf(
            16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
            2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25,
        )
        IntArray(64) { input ->
            val index = (input and 0x20) or ((input and 0x1f) ushr 1) or ((input and 1) shl 4)
            permute(values[index].toLong() shl (28 - box * 4), 32, rule).toInt()
        }
    }

    private val schedules = arrayOf(
        keySchedule("!@#)(NHL", decrypt = true),
        keySchedule("123ZXC!@", decrypt = false),
        keySchedule("!@#)(*$%", decrypt = true),
    )

    private val header = "9825b0ace3028368e8fc6c".hexToByteArray()
    private val mask = (
        "c34ad6ca9067f752d8a166629f5b0900c35e95239f13117ed8923fbc90bb740e" +
        "c347743d90aa3f51d8f411849fde951dc3c609d59ffa66f9d8f0f7a090a1d6f3" +
        "c3f3d6a190a0f7f0d8f966fa9fd509c6c31d95de9f8411f4d8513faa903d7447" +
        "c30e74bb90bc3f92d87e11139f23955ec300095b9f6266a1d852f76790cad64a"
    ).hexToByteArray()
}
