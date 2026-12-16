package app.echo.platform.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class WidgetArtworkCacheTest {
    @Test fun progressRefreshesDoNotExtendAnArtworkMiss() {
        val cache = WidgetArtworkCache<String>(1)
        val failure = cache.store("track", null, 4_000)

        assertSame(failure, cache.get("track", 19_000))
        assertSame(failure, cache.get("track", 33_999))
        assertEquals(34_000L, failure.retryAt)
        assertNull(cache.get("track", 34_000))

        val available = cache.store("track", "cover", 34_100)
        assertEquals("cover", available.image)
        assertNull(available.retryAt)
        assertSame(available, cache.get("track", 50_000))
        assertNull(cache.get("track", 634_100))
    }

    @Test fun thumbnailCacheKeepsTheMostRecentlyUsedEntries() {
        val cache = WidgetArtworkCache<String>(2)
        val first = cache.store("first", "a", 10)
        cache.store("second", "b", 20)
        assertSame(first, cache.get("first", 30))
        cache.store("third", "c", 40)

        assertNull(cache.get("second", 50))
        assertSame(first, cache.get("first", 50))
        assertEquals("c", cache.get("third", 50)?.image)
    }
}
