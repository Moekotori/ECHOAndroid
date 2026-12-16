package app.echo.platform

import java.io.IOException
import java.net.SocketTimeoutException
import java.net.URI
import java.net.UnknownHostException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.xml.sax.SAXParseException

class PodcastSubscribeInputTest {
    @Test fun normalizesPastedAddresses() {
        assertEquals("https://example.com/feed.xml", PodcastAddress.normalize("  example.com/feed.xml "))
        assertEquals("https://example.com/rss", PodcastAddress.normalize("feed://example.com/rss"))
        assertEquals("http://example.com/rss", PodcastAddress.normalize("feed:http://example.com/rss"))
        assertEquals("https://example.com/rss", PodcastAddress.normalize("itpc://example.com/rss"))
        assertEquals("https://example.com/rss", PodcastAddress.normalize("PCAST://example.com/rss"))
        assertEquals("https://example.com/rss?a=1", PodcastAddress.normalize("https://example.com/rss?a=1#top"))
        assertEquals("http://example.com/rss", PodcastAddress.normalize("http://example.com/rss"))
    }

    @Test fun rejectsNonAddresses() {
        for (raw in listOf("", "   ", "not an address", "localhost", "ftp://example.com/rss",
            "https://user:pass@example.com/rss", "https:///rss")) {
            assertNull(raw, PodcastAddress.normalize(raw))
        }
    }

    @Test fun findsAppleShowIds() {
        assertEquals("1234567", PodcastAddress.appleId(URI("https://podcasts.apple.com/cn/podcast/%E8%8A%82%E7%9B%AE/id1234567?i=1000")))
        assertEquals("1234567", PodcastAddress.appleId(URI("https://itunes.apple.com/us/podcast/x/id1234567")))
        assertEquals("98765", PodcastAddress.appleId(URI("https://itunes.apple.com/lookup?country=cn&id=98765")))
        assertNull(PodcastAddress.appleId(URI("https://podcasts.apple.com/cn/browse")))
    }

    @Test fun classifiesDataLayerFailures() {
        fun code(error: Throwable) = PodcastFailure.classify(error).code
        assertEquals(PodcastFailure.Http, code(IOException("Podcast HTTP 403")))
        assertEquals("403", PodcastFailure.classify(IOException("Podcast HTTP 403")).message)
        assertEquals(PodcastFailure.TooLarge, code(IOException("Podcast response too large")))
        assertEquals(PodcastFailure.Timeout, code(SocketTimeoutException("timeout")))
        assertEquals(PodcastFailure.Network, code(UnknownHostException("feeds.example")))
        assertEquals(PodcastFailure.NotFeed, code(IllegalArgumentException("Expected RSS 2.0")))
        assertEquals(PodcastFailure.NotFeed, code(SAXParseException("mismatched tag", null)))
        assertEquals(PodcastFailure.NoEpisodes, code(IllegalArgumentException("No audio episodes")))
        assertEquals(PodcastFailure.Limit, code(IllegalStateException("Subscription limit")))
        assertEquals(PodcastFailure.InvalidAddress, code(IllegalArgumentException("Failed requirement.")))
        // Messages that may carry addresses never cross the channel.
        assertEquals("", PodcastFailure.classify(UnknownHostException("secret.example")).message)
    }
}
