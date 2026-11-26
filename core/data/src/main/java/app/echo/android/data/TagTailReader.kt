package app.echo.android.data

import java.io.FileInputStream
import java.io.InputStream
import java.io.IOException

/** Random access is a capability that decorators must preserve, not a concrete stream type. */
internal interface TagTailReader {
    val canReadTail: Boolean get() = true
    fun tail(count: Int): ByteArray?
}

internal fun readTagTail(input: InputStream, count: Int, requireSeekable: Boolean = false): ByteArray? {
    require(count >= 0)
    return when (input) {
        is TagTailReader -> {
            if (requireSeekable && !input.canReadTail) throw IOException("Audio tag tail is unavailable")
            input.tail(count)
        }
        is FileInputStream -> {
            val channel = input.channel
            val previous = channel.position()
            try {
                if (channel.size() < count) null else {
                    channel.position(channel.size() - count)
                    input.tagBytes(count)
                }
            } finally { channel.position(previous) }
        }
        else -> if (requireSeekable) throw IOException("Audio tag tail is unavailable") else null
    }
}
