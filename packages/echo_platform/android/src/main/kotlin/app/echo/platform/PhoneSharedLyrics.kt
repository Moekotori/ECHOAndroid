package app.echo.platform

import android.content.Context
import android.net.Uri
import app.echo.android.connect.EchoLinkHttpReply
import app.echo.android.connect.EchoPhoneLyrics
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.readBoundedEmbeddedLyrics
import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.lyrics.ImportedLyricsStore
import app.echo.android.lyrics.LocalLyricsSidecarReader
import app.echo.android.lyrics.LyricsClipPolicy
import app.echo.android.lyrics.LyricsContentPolicy
import app.echo.android.lyrics.LyricsSidecarNames
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.lyrics.EchoLyrics
import org.json.JSONObject
import java.util.Locale

internal class PhoneSharedLyrics(private val context: Context, private val stored: LocalTrackLyrics) {
    private val offsets = ImportedLyricsStore(context.applicationContext)

    suspend fun read(row: LibraryTrackEntity): EchoPhoneLyrics? {
        val priority = stored.sharedPriority
        fun cached() = LyricsContentPolicy.readable(stored.readCached(row, touchLastAccess = false))
        val lyrics = LyricsContentPolicy.readable(stored.selectedForSharing(row.id))
            ?: (if (priority == "online") {
                cached() ?: localLyrics(row, fileFirst = false)
            } else {
                localLyrics(row, fileFirst = priority == "file") ?: cached()
            })
            ?: return null
        return EchoPhoneLyrics(row.title, row.artist, row.album, row.durationMs, lyrics, offsets.lyricsOffsetForTrack(row.id))
    }

    private fun localLyrics(row: LibraryTrackEntity, fileFirst: Boolean): EchoLyrics? {
        val source = Uri.parse(CueSheetPolicy.playbackUri(row.contentUri))
        val clipped = row.clipStartMs > 0 || row.clipEndMs > 0 || CueSheetPolicy.isCueTrackId(row.id)
        fun sidecar(): EchoLyrics? {
            val reader = LocalLyricsSidecarReader(context)
            val names = LyricsSidecarNames.candidates(row.fileName ?: source.lastPathSegment, row.title, clipped)
            return LyricsContentPolicy.readable(reader.load(reader.list(row, source), names) {
                LyricsClipPolicy.sidecar(it, row.fileName, row.clipStartMs, row.clipEndMs)
            })
        }
        fun embedded(): EchoLyrics? = runCatching {
            context.contentResolver.openInputStream(source)?.use { readBoundedEmbeddedLyrics(it) }
                ?.let { LyricsClipPolicy.embedded(EchoLyricsParser.parse(it), row.clipStartMs, row.clipEndMs) }
                ?.let(LyricsContentPolicy::readable)
        }.getOrNull()
        return if (fileFirst) sidecar() ?: embedded() else embedded() ?: sidecar()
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
            val start = line.getLong("timeMs")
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
    return if (body.toByteArray(Charsets.UTF_8).size <= 512 * 1024) EchoLinkHttpReply(body = body)
        else EchoLinkHttpReply(413, "{\"error\":\"phone_lyrics_too_large\"}")
}

private fun singleLine(value: String) = value.replace('\r', ' ').replace('\n', ' ')

private fun lrcTimestamp(ms: Long) = "%02d:%02d.%03d".format(Locale.ROOT, ms / 60_000, (ms / 1_000) % 60, ms % 1_000)
