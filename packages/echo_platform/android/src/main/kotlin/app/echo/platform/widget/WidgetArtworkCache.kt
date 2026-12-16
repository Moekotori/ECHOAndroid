package app.echo.platform.widget

internal data class WidgetArtwork<T : Any>(val image: T?, private val expiresAt: Long) {
    val retryAt: Long? get() = expiresAt.takeIf { image == null }
    fun isFresh(now: Long): Boolean = now < expiresAt
}

/** A cached miss expires even when progress or lyrics repaint the widget repeatedly. */
internal class WidgetArtworkCache<T : Any>(private val capacity: Int) {
    private val entries = LinkedHashMap<String, WidgetArtwork<T>>(capacity, .75f, true)

    fun get(key: String, now: Long): WidgetArtwork<T>? = entries[key]?.takeIf { it.isFresh(now) }

    fun store(key: String, image: T?, now: Long): WidgetArtwork<T> {
        val cached = WidgetArtwork(image, now + if (image == null) 30_000 else 600_000)
        entries[key] = cached
        while (entries.size > capacity) entries.remove(entries.keys.first())
        return cached
    }
}
