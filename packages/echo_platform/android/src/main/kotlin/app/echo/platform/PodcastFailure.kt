package app.echo.platform

import java.io.IOException
import java.io.InterruptedIOException
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import kotlinx.coroutines.TimeoutCancellationException
import org.xml.sax.SAXException

/**
 * A podcast subscription failure with a code Flutter can explain. The data layer reports
 * failures as plain exceptions and messages; [classify] maps them to these codes.
 */
internal class PodcastFailure(val code: String, message: String) : Exception(message) {
    companion object {
        const val InvalidAddress = "podcastInvalidAddress"
        const val NoPublicFeed = "podcastNoPublicFeed"
        const val Timeout = "podcastTimeout"
        const val Network = "podcastNetwork"
        const val Http = "podcastHttp"
        const val NotFeed = "podcastNotFeed"
        const val NoEpisodes = "podcastNoEpisodes"
        const val TooLarge = "podcastTooLarge"
        const val Limit = "podcastLimit"

        fun classify(error: Throwable): PodcastFailure {
            if (error is PodcastFailure) return error
            val message = error.message.orEmpty()
            val code = when {
                error is TimeoutCancellationException || error is InterruptedIOException -> Timeout
                message.startsWith("Podcast HTTP ") -> Http
                message == "Podcast response too large" -> TooLarge
                message == "Podcast redirect limit" || message == "Invalid RSS redirect" -> Http
                message == "No audio episodes" -> NoEpisodes
                message == "Subscription limit" -> Limit
                error is SAXException || message == "Expected RSS 2.0" || message == "Invalid podcast feed" -> NotFeed
                error is UnknownHostException || error is SSLException || error is IOException -> Network
                // The address check in the data layer is a bare require().
                error is IllegalArgumentException -> InvalidAddress
                else -> return PodcastFailure(Network, "Could not subscribe")
            }
            // Only the HTTP status leaves this process: messages from feeds may echo URLs.
            val detail = if (code == Http) message.removePrefix("Podcast HTTP ").takeIf { it.all(Char::isDigit) }.orEmpty() else ""
            return PodcastFailure(code, detail)
        }
    }
}
