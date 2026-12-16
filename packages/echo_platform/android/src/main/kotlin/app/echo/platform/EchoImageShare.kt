package app.echo.platform

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class EchoImageShareProvider : FileProvider()

internal suspend fun shareEchoImage(activity: Activity, png: ByteArray) {
    require(png.size in 8..(2 * 1024 * 1024))
    require(png.take(8) == listOf(-119, 80, 78, 71, 13, 10, 26, 10).map(Int::toByte))
    shareEchoFile(activity, "ECHO.png", "image/png", png)
}

internal suspend fun shareEchoFile(activity: Activity, name: String, mime: String, bytes: ByteArray) {
    val file = withContext(Dispatchers.IO) {
        val cache = File(activity.cacheDir, "echo-shared-images")
        check(cache.isDirectory || cache.mkdirs())
        val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        cache.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
        File.createTempFile("echo-", ".${name.substringAfterLast('.')}", cache).also { it.writeBytes(bytes) }
    }
    val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.echo-shared-images", file, name)
    withContext(Dispatchers.Main) {
        activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri("ECHO", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }, null))
    }
}
