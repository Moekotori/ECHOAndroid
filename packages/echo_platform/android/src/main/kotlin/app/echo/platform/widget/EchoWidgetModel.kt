package app.echo.platform.widget

import app.echo.platform.R

/** The six home screen widgets and the parts each layout contains. */
internal enum class EchoWidgetKind(
    val layout: Int,
    val provider: Class<out EchoWidgetProvider>,
    /** Cover edge in dp; 0 means the cover fills the widget. */
    val coverDp: Int,
    /** Inner radius = widget radius 26 dp − padding. */
    val coverRadiusDp: Int,
    val parts: Set<EchoWidgetPart>,
) {
    Mini(R.layout.echo_widget_mini, EchoMiniWidget::class.java, 68, 16,
        setOf(EchoWidgetPart.Subtitle, EchoWidgetPart.DeviceIcon, EchoWidgetPart.Progress, EchoWidgetPart.Next)),
    Cover(R.layout.echo_widget_cover, EchoCoverWidget::class.java, 0, 26, setOf(EchoWidgetPart.Chip)),
    Control(R.layout.echo_widget_control, EchoControlWidget::class.java, 58, 12,
        setOf(EchoWidgetPart.Subtitle, EchoWidgetPart.DeviceIcon, EchoWidgetPart.RateTag, EchoWidgetPart.Previous,
            EchoWidgetPart.Next)),
    Standard(R.layout.echo_widget_standard, EchoStandardWidget::class.java, 164, 14,
        setOf(EchoWidgetPart.Subtitle, EchoWidgetPart.DeviceIcon, EchoWidgetPart.Device, EchoWidgetPart.RateTag,
            EchoWidgetPart.FormatTag, EchoWidgetPart.Progress, EchoWidgetPart.Times, EchoWidgetPart.Favorite,
            EchoWidgetPart.Previous, EchoWidgetPart.Next)),
    Lyrics(R.layout.echo_widget_lyrics, EchoLyricsWidget::class.java, 38, 10,
        setOf(EchoWidgetPart.Subtitle, EchoWidgetPart.Lyrics, EchoWidgetPart.Next)),
    Large(R.layout.echo_widget_large, EchoLargeWidget::class.java, 132, 12,
        setOf(EchoWidgetPart.Subtitle, EchoWidgetPart.DeviceIcon, EchoWidgetPart.Device, EchoWidgetPart.Album,
            EchoWidgetPart.RateTag, EchoWidgetPart.FormatTag, EchoWidgetPart.Progress, EchoWidgetPart.Times,
            EchoWidgetPart.Favorite, EchoWidgetPart.Previous, EchoWidgetPart.Next, EchoWidgetPart.Repeat,
            EchoWidgetPart.Queue)),
}

internal enum class EchoWidgetPart {
    Subtitle, DeviceIcon, Device, Album, RateTag, FormatTag, Progress, Times, Favorite, Previous, Next, Repeat,
    Lyrics, Queue, Chip,
}

internal data class EchoWidgetQueueItem(
    /** Index in the player's queue; -1 for items that cannot be jumped to. */
    val index: Int,
    val title: String,
    val artist: String,
    val durationMs: Long,
    val artworkUri: String?,
    val playUri: String?,
    val key: String,
)

/** What every widget shows. Remote PC playback replaces the local one while the app is in remote mode. */
internal data class EchoWidgetModel(
    val idle: Boolean = true,
    val mediaId: String? = null,
    val title: String = "",
    val artist: String = "",
    val album: String? = null,
    val playing: Boolean = false,
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    /** `SystemClock.elapsedRealtime()` when [positionMs] was observed. */
    val observedAt: Long = 0,
    val playbackRate: Double = 1.0,
    /** PC name while remote controlling; null for this phone. */
    val device: String? = null,
    val format: String? = null,
    val rate: String? = null,
    /** Null when the track cannot be added to favorites. */
    val favorite: Boolean? = null,
    val hue: Float = DefaultHue,
    val artworkUri: String? = null,
    val playUri: String? = null,
    val hasNext: Boolean = false,
    val hasPrevious: Boolean = false,
    val repeat: Boolean = false,
    val queue: List<EchoWidgetQueueItem> = emptyList(),
    val queuePosition: Int? = null,
    val queueTotal: Int? = null,
) {
    val remote: Boolean get() = device != null

    fun positionAt(now: Long): Long {
        val position = if (playing) positionMs + ((now - observedAt) * playbackRate).toLong() else positionMs
        return if (durationMs > 0) position.coerceIn(0, durationMs) else position.coerceAtLeast(0)
    }

    /** Everything except the moving position; equal keys only need a progress refresh. */
    fun visualKey(): EchoWidgetModel = copy(positionMs = 0, observedAt = 0)

    companion object {
        const val DefaultHue = 232f
    }
}

/** Only schedule work for elements whose content can change without a playback event. */
internal fun EchoWidgetModel.nextWidgetRefresh(
    kinds: Set<EchoWidgetKind>, lyrics: EchoWidgetLyricState, now: Long, artworkRetryAt: Long?,
): Long? {
    var wait = when {
        playbackRate != 1.0 && kinds.any { EchoWidgetPart.Times in it.parts } -> 1_000L
        kinds.any { EchoWidgetPart.Progress in it.parts } -> 15_000L
        else -> Long.MAX_VALUE
    }
    val nextLine = (lyrics as? EchoWidgetLyricState.Lines)?.nextAtMs
    if (EchoWidgetKind.Lyrics in kinds && nextLine != null) {
        val until = ((nextLine - positionAt(now)) / playbackRate).toLong()
        wait = minOf(wait, (until + 60).coerceAtLeast(250))
    }
    if (artworkRetryAt != null) wait = minOf(wait, (artworkRetryAt - now).coerceAtLeast(250))
    return wait.takeUnless { it == Long.MAX_VALUE }
}

internal data class EchoWidgetLyricLine(val atMs: Long, val text: String)

/** Lines for one track pushed by the app. An empty list means the track has no lyrics. */
internal data class EchoWidgetLyrics(val trackId: String, val lines: List<EchoWidgetLyricLine>)

internal sealed interface EchoWidgetLyricState {
    data object Idle : EchoWidgetLyricState
    /** The app has not loaded lyrics for this track, usually because it is closed. */
    data object NotLoaded : EchoWidgetLyricState
    data object None : EchoWidgetLyricState
    data class Lines(val previous: String?, val current: String, val next: String?, val nextAtMs: Long?) :
        EchoWidgetLyricState
}

internal fun EchoWidgetLyrics?.stateFor(model: EchoWidgetModel, now: Long): EchoWidgetLyricState {
    if (model.idle) return EchoWidgetLyricState.Idle
    if (this == null || trackId != model.mediaId) return EchoWidgetLyricState.NotLoaded
    if (lines.isEmpty()) return EchoWidgetLyricState.None
    val position = model.positionAt(now)
    val index = lines.indexOfLast { it.atMs <= position }.coerceAtLeast(0)
    return EchoWidgetLyricState.Lines(
        previous = lines.getOrNull(index - 1)?.text,
        current = lines[index].text,
        next = lines.getOrNull(index + 1)?.text,
        nextAtMs = lines.getOrNull(index + 1)?.atMs,
    )
}
