package app.echo.platform

import app.echo.android.plugin.PluginLimits
import java.net.HttpURLConnection
import java.net.URI
import java.util.concurrent.TimeUnit

internal data class DownloadedPluginPackage(val bytes: ByteArray, val host: String)

internal fun downloadPluginPackage(link: String): DownloadedPluginPackage {
    var uri = checkedPackageUri(link)
    val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(12)
    fun remainingMillis(): Int {
        val millis = TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime())
        require(millis > 0)
        return millis.coerceAtMost(3_000).toInt()
    }

    repeat(4) { redirectCount ->
        val connection = uri.toURL().openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = remainingMillis()
            connection.readTimeout = remainingMillis()
            when (connection.responseCode) {
                HttpURLConnection.HTTP_OK -> {
                    require(connection.contentLengthLong <= PluginLimits.MaxZipBytes)
                    val bytes = connection.inputStream.use { input ->
                        input.readBytesBounded(PluginLimits.MaxZipBytes) {
                            connection.readTimeout = remainingMillis()
                        }
                    }
                    remainingMillis()
                    return DownloadedPluginPackage(bytes, uri.host)
                }
                301, 302, 303, 307, 308 -> {
                    require(redirectCount < 3)
                    val location = requireNotNull(connection.getHeaderField("Location"))
                    uri = checkedPackageUri(uri.resolve(location).toString())
                }
                else -> error("Plugin download failed")
            }
        } finally {
            connection.disconnect()
        }
    }
    error("Too many plugin download redirects")
}

private fun checkedPackageUri(link: String): URI {
    require(link.length in 1..2_048)
    val uri = URI(link)
    require(uri.scheme.equals("https", ignoreCase = true) && !uri.host.isNullOrEmpty())
    require(uri.rawUserInfo == null && uri.rawFragment == null)
    return uri
}
