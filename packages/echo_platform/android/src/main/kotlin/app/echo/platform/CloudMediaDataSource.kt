package app.echo.platform

import android.content.Context
import android.net.Uri
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.datasource.ContentDataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.okhttp.OkHttpDataSource
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient

@UnstableApi
internal class CloudMediaDataSource(context: Context, private val library: MobileCloudLibrary) : DataSource {
    private val http = factory.createDataSource()
    private val file = FileDataSource()
    private val content = ContentDataSource(context)
    private val smb = CloudSmbDataSource(library)
    private var active: DataSource = http
    private var stableUri: Uri? = null

    override fun addTransferListener(transferListener: TransferListener) {
        http.addTransferListener(transferListener)
        file.addTransferListener(transferListener)
        content.addTransferListener(transferListener)
        smb.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long = withoutPrivateDetails {
        stableUri = dataSpec.uri
        val mounted = library.mountedUri(dataSpec.uri)
        if (mounted != null) {
            active = content
            return@withoutPrivateDetails content.open(dataSpec.buildUpon().setUri(mounted).build())
        }
        if (dataSpec.uri.pathSegments.firstOrNull()?.startsWith("smb-") == true) {
            active = smb
            return@withoutPrivateDetails smb.open(dataSpec)
        }
        val local = library.offlineMedia(dataSpec.uri)
        if (local != null) {
            active = if (local.scheme == "content") content else file
            return@withoutPrivateDetails active.open(dataSpec.buildUpon().setUri(local).build())
        }
        active = http
        val stream = runBlocking { withTimeout(25_000) { library.stream(dataSpec.uri) } }
        try {
            open(dataSpec, stream)
        } catch (error: InvalidResponseCodeException) {
            if (error.responseCode !in setOf(401, 403)) throw error
            val refreshed = runBlocking { withTimeout(25_000) { library.refreshStream(dataSpec.uri, stream) } }
                ?: throw error
            http.close()
            open(dataSpec, refreshed)
        }
    }

    private fun open(dataSpec: DataSpec, stream: CloudStream): Long {
        val headers = dataSpec.httpRequestHeaders.filterKeys { !it.equals("Authorization", ignoreCase = true) }
        val authorization = stream.authorization?.let { mapOf("Authorization" to it) }.orEmpty()
        return http.open(dataSpec.buildUpon().setUri(stream.url.toString())
            .setHttpRequestHeaders(headers + stream.headers + authorization).build())
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
        withoutPrivateDetails { active.read(buffer, offset, length) }

    override fun getUri(): Uri? = stableUri

    override fun close() {
        stableUri = null
        withoutPrivateDetails { active.close() }
    }

    private inline fun <T> withoutPrivateDetails(block: () -> T): T = try {
        block()
    } catch (error: Exception) {
        throw CloudPlaybackIOException(cloudPlaybackFailure(error) ?: CloudPlaybackFailure.Unavailable)
    }

    private companion object {
        // OkHttp drops Authorization on cross-origin redirects (OpenList can redirect to a storage CDN).
        val factory = OkHttpDataSource.Factory(OkHttpClient.Builder()
            .connectTimeout(8, TimeUnit.SECONDS)
            .addNetworkInterceptor { chain ->
                val request = chain.request()
                val response = chain.proceed(request)
                try {
                    NavidromeZConnect.check(response)
                } catch (error: IOException) {
                    response.close()
                    throw error
                }
                val destination = response.header("Location")?.let(request.url::resolve)
                val authenticated = request.header("Cookie") != null || request.header("X-Emby-Token") != null
                val differentOrigin = destination != null && (destination.host != request.url.host ||
                    destination.port != request.url.port || destination.scheme != request.url.scheme)
                if (response.isRedirect && ((request.url.isHttps && destination?.isHttps == false) ||
                    (authenticated && differentOrigin))) {
                    response.close()
                    throw IOException("Cloud audio redirect to an incompatible origin")
                }
                response
            }
            .build())
    }
}
