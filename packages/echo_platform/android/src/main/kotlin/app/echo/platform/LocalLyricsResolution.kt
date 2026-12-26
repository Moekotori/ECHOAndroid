package app.echo.platform

import app.echo.android.model.lyrics.EchoLyrics

/** Preserve explicit source choices and upgrade only a matching vocal text to word timing. */
internal suspend fun chooseLocalLyrics(
    embedded: EchoLyrics?,
    embeddedFirst: Boolean,
    paths: List<String>,
    read: suspend (String) -> EchoLyrics?,
): Pair<EchoLyrics, String?>? {
    fun EchoLyrics.wordTimed() = lines.any { !it.isBackground && it.words.isNotEmpty() }
    fun EchoLyrics.vocals() = lines.filterNot { it.isBackground }.joinToString("") { it.text }.filterNot(Char::isWhitespace)
    fun stem(path: String) = path.substringAfterLast('/').lowercase()
        .replace(Regex("""(?:\.echo-lyrics|\.lyrics|\.lyricsfile)?\.[^.]+$"""), "").filterNot { it in "._- " }
    val preferred = embedded?.takeIf { embeddedFirst && it.isSynced }
    if (preferred?.wordTimed() == true) return preferred to null
    var plain: Pair<EchoLyrics, String?>? = embedded?.takeIf { embeddedFirst }?.let { it to null }
    var timed: Pair<EchoLyrics, String?>? = preferred?.let { it to null }
    for (path in paths.take(32)) {
        val selected = timed?.second
        if (selected != null && stem(selected) != stem(path)) continue
        val file = read(path) ?: continue
        if (file.isSynced) {
            if (file.wordTimed() && (preferred == null || file.vocals() == preferred.vocals())) return file to path
            if (timed == null) timed = file to path
        } else if (plain == null) plain = file to path
    }
    return timed ?: embedded?.takeIf { it.isSynced }?.let { it to null } ?: plain ?: embedded?.let { it to null }
}
