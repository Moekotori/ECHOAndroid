package app.echo.platform

import app.echo.android.plugin.PluginExecutionBudget
import app.echo.android.plugin.PluginHttp
import app.echo.android.plugin.PluginHttpExchange
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URI

// Adapted from the pinned ECHOAndroid app/plugin/EchoPluginHttp.kt; same license.
internal fun openMobilePluginHttp(uri: URI): PluginHttpExchange {
    require(uri.scheme?.lowercase() in setOf("http", "https") && uri.userInfo == null)
    val connection = uri.toURL().openConnection() as HttpURLConnection
    return try {
        connection.instanceFollowRedirects = false
        connection.connectTimeout = PluginExecutionBudget.remainingMillis()
        connection.readTimeout = PluginExecutionBudget.remainingMillis()
        connection.setRequestProperty("User-Agent", "ECHOPlugin/1")
        val status = connection.responseCode
        val location = connection.getHeaderField("Location")
        val stream = if (status in 200..299) connection.inputStream else connection.errorStream
        PluginHttpExchange(status, location, stream?.use { it.readBytesBounded(PluginHttp.MaxBodyBytes) {
            connection.readTimeout = PluginExecutionBudget.remainingMillis()
        } } ?: ByteArray(0))
    } finally { connection.disconnect() }
}

internal fun InputStream.readBytesBounded(max: Int, beforeRead: () -> Unit = {}): ByteArray {
    val output = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        beforeRead()
        val remaining = max - output.size()
        val read = read(buffer, 0, minOf(buffer.size, remaining + 1))
        if (read < 0) return output.toByteArray()
        require(read <= remaining) { "too large" }
        output.write(buffer, 0, read)
    }
}
