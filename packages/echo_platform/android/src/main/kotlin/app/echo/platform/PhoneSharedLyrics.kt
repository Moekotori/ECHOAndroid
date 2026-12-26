package app.echo.platform

import app.echo.android.connect.EchoLinkHttpReply
import app.echo.android.connect.EchoPhoneLyrics
import app.echo.android.data.LibraryTrackEntity
import org.json.JSONObject
import java.util.Locale

internal class PhoneSharedLyrics(private val stored: LocalTrackLyrics) {
    suspend fun read(row: LibraryTrackEntity): EchoPhoneLyrics? {
        val lyrics = stored.resolvedForPlayback(row) ?: return null
        return EchoPhoneLyrics(row.title, row.artist, row.album, row.durationMs,
            stored.calibrated(row.id, lyrics), stored.personalOffset(row.id))
    }
}

/** GPUI's player consumes syncedText. Keep the structured lines for other phone protocol clients. */
internal fun withGpuiTimedLyrics(reply: EchoLinkHttpReply): EchoLinkHttpReply {
    if (reply.status != 200) return reply
    val response = JSONObject(reply.body)
    val lyrics = response.optJSONObject("lyrics") ?: return reply
    if (lyrics.optString("kind") != "synced") return reply
    val lines = lyrics.getJSONArray("lines")
    val text = buildString {
        for (index in 0 until lines.length()) {
            val line = lines.getJSONObject(index)
            val start = line.optLong("timeMs", -1L)
            if (start < 0L) continue
            append('[').append(lrcTimestamp(start)).append(']')
            val words = line.getJSONArray("words")
            if (words.length() == 0) {
                append(singleLine(line.getString("text")))
            } else {
                for (word in 0 until words.length()) {
                    val part = words.getJSONObject(word)
                    append('<').append(lrcTimestamp(part.getLong("startMs").coerceAtLeast(start))).append('>')
                    append(singleLine(part.getString("text")))
                }
                val end = words.getJSONObject(words.length() - 1).optLong("endMs", -1L)
                if (end >= start) append('<').append(lrcTimestamp(end)).append('>')
            }
            append('\n')
        }
    }
    lyrics.put("syncedText", text)
    val body = response.toString()
    return if (body.toByteArray(Charsets.UTF_8).size <= 512 * 1024) EchoLinkHttpReply(body = body) else reply
}

private fun singleLine(value: String) = value.replace('\r', ' ').replace('\n', ' ')

private fun lrcTimestamp(ms: Long) = "%02d:%02d.%03d".format(Locale.ROOT, ms / 60_000, (ms / 1_000) % 60, ms % 1_000)
