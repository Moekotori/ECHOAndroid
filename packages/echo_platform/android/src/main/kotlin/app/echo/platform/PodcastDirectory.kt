package app.echo.platform

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Apple Podcasts public directory: genre charts and search, no account or key.
 * Charts only carry IDs, so a second lookup call resolves the RSS feed and artwork.
 */
internal class PodcastDirectory(private val userAgent: String = "ECHO Mobile") {
    suspend fun top(genre: String, country: String): List<Map<String, String>> = withContext(Dispatchers.IO) {
        val cc = region(country)
        val genrePath = genre.takeIf { it.matches(Regex("\\d{4,5}")) }?.let { "genre=$it/" }.orEmpty()
        val chart = JSONObject(fetch("https://itunes.apple.com/$cc/rss/toppodcasts/limit=$ChartSize/${genrePath}json"))
            .getJSONObject("feed").optJSONArray("entry") ?: JSONArray()
        val ids = (0 until chart.length()).mapNotNull {
            chart.optJSONObject(it)?.optJSONObject("id")?.optJSONObject("attributes")?.optString("im:id")?.takeIf(String::isNotBlank)
        }
        if (ids.isEmpty()) return@withContext emptyList()
        val found = shows(fetch("https://itunes.apple.com/lookup?country=$cc&id=${ids.joinToString(",")}"))
            .associateBy { it.getValue("id") }
        ids.mapNotNull(found::get)
    }

    suspend fun search(term: String, country: String): List<Map<String, String>> = withContext(Dispatchers.IO) {
        val query = term.trim().take(80)
        if (query.length < 2) return@withContext emptyList()
        val encoded = URLEncoder.encode(query, "UTF-8")
        shows(fetch("https://itunes.apple.com/search?media=podcast&entity=podcast&limit=$SearchSize&country=${region(country)}&term=$encoded"))
    }

    /** The RSS address of one Apple Podcasts show, or null when Apple lists none. */
    suspend fun feedUrl(id: String): String? = withContext(Dispatchers.IO) {
        if (!id.all(Char::isDigit) || id.length > 15) return@withContext null
        shows(fetch("https://itunes.apple.com/lookup?id=$id")).firstOrNull()?.get("feedUrl")
    }

    private fun shows(body: String): List<Map<String, String>> {
        val results = JSONObject(body).optJSONArray("results") ?: return emptyList()
        return (0 until results.length()).mapNotNull { index ->
            val row = results.optJSONObject(index) ?: return@mapNotNull null
            val feed = row.optString("feedUrl")
            val title = row.optString("collectionName").trim()
            if (title.isEmpty() || !(feed.startsWith("https://") || feed.startsWith("http://"))) return@mapNotNull null
            mapOf(
                "id" to row.optLong("collectionId").toString(),
                "title" to title,
                "author" to row.optString("artistName").trim(),
                "feedUrl" to feed,
                "artwork" to row.optString("artworkUrl600").ifEmpty { row.optString("artworkUrl100") },
                "genre" to row.optString("primaryGenreName"),
            )
        }
    }

    private fun fetch(url: String): String {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 10_000
            connection.readTimeout = 10_000
            connection.setRequestProperty("User-Agent", userAgent)
            connection.setRequestProperty("Accept", "application/json")
            if (connection.responseCode !in 200..299) throw IOException("Podcast directory HTTP ${connection.responseCode}")
            connection.inputStream.use { stream ->
                val bytes = stream.readNBytesCapped(MaxBodyBytes)
                return String(bytes, Charsets.UTF_8)
            }
        } finally {
            connection.disconnect()
        }
    }

    private fun java.io.InputStream.readNBytesCapped(limit: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (true) {
            val read = read(buffer)
            if (read < 0) break
            out.write(buffer, 0, read)
            if (out.size() > limit) throw IOException("Podcast directory response too large")
        }
        return out.toByteArray()
    }

    private fun region(country: String) = country.trim().lowercase().takeIf { it.matches(Regex("[a-z]{2}")) } ?: "us"

    private companion object {
        const val ChartSize = 30
        const val SearchSize = 30
        const val MaxBodyBytes = 1024 * 1024
    }
}
