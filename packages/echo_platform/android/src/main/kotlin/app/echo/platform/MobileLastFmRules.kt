package app.echo.platform

import app.echo.android.data.LastFmTrack
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.model.radio.EchoRadioStation

/** Uses the same distributed ECHO application identity as GPUI. */
internal object MobileLastFmApplication {
    private const val key = "c9badea6f4f4d280800653b9458d3dbd"
    private const val secret = "0f6494a849ea09829817963350eab8e7"

    val apiKey: String get() = BuildConfig.ECHO_LASTFM_API_KEY.ifEmpty { key }
    val sharedSecret: String get() = BuildConfig.ECHO_LASTFM_API_SECRET.ifEmpty { secret }
}

internal object MobileLastFmRules {
    fun thresholdMs(durationMs: Long): Long = (durationMs / 2).coerceIn(30_000, 240_000)

    fun shouldScrobble(durationMs: Long, listenedMs: Long): Boolean =
        listenedMs >= thresholdMs(durationMs)

    fun track(ref: EchoTrackRef, durationMs: Long): LastFmTrack? {
        if (EchoRadioStation.isRadio(ref.id) || ref.id.startsWith("podcast:") || ref.id.startsWith("streaming:")) return null
        val uri = runCatching { java.net.URI(ref.uri) }.getOrNull()
        val file = clean(uri?.path?.substringAfterLast('/')?.substringBeforeLast('.').orEmpty())
            .takeUnless { uri?.scheme == "content" && it.all(Char::isDigit) }.orEmpty()
        val titleTag = clean(ref.title)
        val split = splitCredit(titleTag) ?: splitCredit(file)
        val title = first(listOf(titleTag, split?.second, file), "unknown title", "unknown track") ?: return null
        val artist = first(listOf(ref.artist, ref.albumArtist, split?.first), "unknown artist", "<unknown>")
            ?: "Unknown Artist"
        val album = first(listOf(ref.album), "unknown album")
        return LastFmTrack(ref.id, title.take(500), artist.take(500), album?.take(500), maxOf(ref.durationMs, durationMs))
    }

    private fun first(values: List<String?>, vararg unknown: String): String? =
        values.filterNotNull().map(::clean).firstOrNull { candidate ->
            candidate.isNotEmpty() && unknown.none { it.equals(candidate, ignoreCase = true) }
        }

    private val spaces = Regex("[\\s\\p{Z}\\u0085]+")
    private fun clean(value: String): String =
        java.text.Normalizer.normalize(value, java.text.Normalizer.Form.NFKC).replace(spaces, " ").trim()

    private fun splitCredit(value: String): Pair<String, String>? {
        for (separator in listOf(" - ", " -- ", " | ", " _ ", " / ", " – ", " — ")) {
            val index = value.indexOf(separator)
            if (index < 0) continue
            val artist = value.substring(0, index).trim()
            val title = value.substring(index + separator.length).trim()
            if (artist.isNotEmpty() && title.isNotEmpty()) return artist to title
        }
        return null
    }
}
