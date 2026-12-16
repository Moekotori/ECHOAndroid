package app.echo.platform

import java.net.URI

/**
 * Turns what a person pastes into a subscribable RSS address: adds a missing scheme, accepts
 * feed://, itpc://, pcast:// and podcast:// links, and resolves Apple Podcasts show links through
 * the public lookup. Page links of apps without public RSS fail with [PodcastFailure.NoPublicFeed].
 */
internal class PodcastAddress(private val directory: PodcastDirectory) {
    suspend fun resolve(raw: String): String {
        val url = normalize(raw) ?: throw PodcastFailure(PodcastFailure.InvalidAddress, "")
        val uri = URI(url)
        val host = uri.host.lowercase()
        if (host == "podcasts.apple.com" || host == "itunes.apple.com") {
            val id = appleId(uri) ?: throw PodcastFailure(PodcastFailure.InvalidAddress, "")
            return directory.feedUrl(id) ?: throw PodcastFailure(PodcastFailure.NoPublicFeed, "")
        }
        if (host == "xiaoyuzhoufm.com" || host.endsWith(".xiaoyuzhoufm.com")) {
            throw PodcastFailure(PodcastFailure.NoPublicFeed, "")
        }
        return url
    }

    companion object {
        private val feedSchemes = listOf("feed", "itpc", "pcast", "podcast")

        /** A valid http(s) address for [raw], or null. Fragments are dropped; whitespace inside is rejected. */
        fun normalize(raw: String): String? {
            var text = raw.trim().substringBefore('#')
            if (text.isEmpty() || text.length > 4096 || text.any(Char::isWhitespace)) return null
            val lower = text.lowercase()
            for (scheme in feedSchemes) {
                // feed:https://host/x wraps a full address; feed://host/x stands for https.
                if (lower.startsWith("$scheme:http://") || lower.startsWith("$scheme:https://")) {
                    text = text.substring(scheme.length + 1)
                    break
                }
                if (lower.startsWith("$scheme://")) {
                    text = "https://" + text.substring(scheme.length + 3)
                    break
                }
            }
            if (!text.contains("://")) text = "https://$text"
            return try {
                val uri = URI(text)
                val scheme = uri.scheme?.lowercase()
                val ok = (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank() &&
                    uri.host.contains('.') && uri.rawUserInfo == null
                if (ok) text else null
            } catch (_: Exception) {
                null
            }
        }

        /** The show ID in podcasts.apple.com/…/id123 or itunes.apple.com/…?id=123. */
        fun appleId(uri: URI): String? =
            Regex("""/id(\d{3,})""").find(uri.rawPath.orEmpty())?.groupValues?.get(1)
                ?: uri.rawQuery.orEmpty().split('&').firstNotNullOfOrNull { part ->
                    part.removePrefix("id=").takeIf { part.startsWith("id=") && it.isNotEmpty() && it.all(Char::isDigit) }
                }
    }
}
