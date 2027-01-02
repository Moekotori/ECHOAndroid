package app.echo.platform

import android.content.Context
import android.net.Uri
import android.os.Build
import java.util.zip.ZipInputStream
import android.os.Process
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/** Pinned to the upstream v3 manifest. Only data files are downloaded. */
internal object LyricAlignmentModels {
    private const val BASE = "https://github.com/cwuom/NeriPlayer/releases/download/lyric-alignment-v3/"
    private class Asset(val name: String, val size: Long, val hash: String) {
        fun valid(file: File): Boolean {
            if (!file.isFile || file.length() != size) return false
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(32768)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    digest.update(buffer, 0, read)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) } == hash
        }
    }

    private val assets = listOf(
        Asset("nla-t-v3.pte", 2335712, "ff71e346ac6749751fc7dc18c086ee539607a072d0087f95481d139e54ee41b8"),
        Asset("nla-c-v3.pte", 2335712, "e34ac3dc9b0362e92a8a64abd0c0177ca9998f1fc8bd5643eb527520b655029d"),
        Asset("nla-pron-v3.bin", 3989904, "4dc5fb94d7d2d56cf6fe17abac1a05d048e936a04ee8e3ca57706a7baae10c56"),
    )
    private val client by lazy {
        OkHttpClient.Builder().callTimeout(45, TimeUnit.SECONDS).followSslRedirects(false).build()
    }

    private fun folder(context: Context) = File(context.noBackupFilesDir, "lyrics/nla-v3")

    fun supported() = Process.is64Bit() &&
        Build.SUPPORTED_64_BIT_ABIS.any { it == "arm64-v8a" || it == "x86_64" }

    fun status(context: Context): String {
        if (!supported()) return "unsupported"
        return if (assets.all { it.valid(File(folder(context), it.name)) }) "ready" else "download"
    }

    fun remove(context: Context) {
        val dir = folder(context)
        for (asset in assets) {
            for (suffix in listOf("", ".part")) {
                val file = File(dir, asset.name + suffix)
                if (file.exists() && !file.delete()) throw IOException("Could not remove model")
            }
        }
    }

    /** Only copy the three known data files. In particular never load code or libraries from the zip. */
    suspend fun install(context: Context, uri: Uri) {
        require(supported())
        val dir = folder(context)
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("Cannot create model directory")
        val pending = assets.associateWith { File(dir, it.name + ".part") }
        val found = mutableSetOf<Asset>()
        val job = currentCoroutineContext()
        try {
            ZipInputStream(requireNotNull(context.contentResolver.openInputStream(uri)).buffered()).use { zip ->
                val buffer = ByteArray(32768)
                var bytes = 0L
                var files = 0
                while (true) {
                    val entry = zip.nextEntry ?: break
                    require(++files <= 32)
                    val asset = assets.firstOrNull { it.name == entry.name.substringAfterLast('/') }
                    require(asset == null || found.add(asset))
                    var size = 0L
                    val temp = asset?.let { pending.getValue(it) }
                    temp?.outputStream().use { output ->
                        while (true) {
                            job.ensureActive()
                            val read = zip.read(buffer)
                            if (read < 0) break
                            bytes += read
                            size += read
                            require(bytes <= 24L * 1024 * 1024 && (asset == null || size <= asset.size))
                            output?.write(buffer, 0, read)
                        }
                    }
                }
            }
            require(found.size == assets.size && pending.all { (asset, temp) -> asset.valid(temp) })
            for ((asset, temp) in pending) {
                if (!temp.renameTo(File(dir, asset.name))) throw IOException("Could not install model")
            }
        } finally {
            pending.values.forEach { it.delete() }
        }
    }

    suspend fun files(context: Context, download: Boolean, checkActive: () -> Unit): List<File> {
        val dir = folder(context)
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("Cannot create model directory")
        val job = currentCoroutineContext()
        return assets.map { asset ->
            checkActive()
            val file = File(dir, asset.name)
            if (asset.valid(file)) return@map file
            if (!download) throw IOException("Missing or damaged model")
            val temp = File(dir, asset.name + ".part")
            try {
                val request = Request.Builder().url(BASE + asset.name).build()
                client.newCall(request).execute().use { response ->
                    if (response.code != 200) throw IOException("Model unavailable")
                    val input = requireNotNull(response.body).byteStream()
                    temp.outputStream().use { output ->
                        val buffer = ByteArray(32768)
                        var size = 0L
                        while (true) {
                            job.ensureActive()
                            checkActive()
                            val count = input.read(buffer)
                            if (count < 0) break
                            size += count
                            if (size > asset.size) throw IOException("Unexpected model length")
                            output.write(buffer, 0, count)
                        }
                    }
                }
                if (!asset.valid(temp) || !temp.renameTo(file)) throw IOException("Invalid model file")
            } finally {
                temp.delete()
            }
            file
        }
    }
}
