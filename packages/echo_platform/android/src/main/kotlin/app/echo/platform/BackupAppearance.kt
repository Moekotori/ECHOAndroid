package app.echo.platform

import android.content.Context
import app.echo.android.model.backup.EchoBackupAsset
import java.io.File
import kotlinx.coroutines.CancellationException

internal data class PreparedAppearance(val images: Map<String, ByteArray>, val font: ByteArray?, val skipped: Int) {
    val count get() = images.size + if (font != null) 1 else 0
}

/** Flutter's DirectoryBackgroundFiles uses the Android application support directory. */
internal class BackupAppearance(
    context: Context,
    private val files: LocalLibraryFiles,
    private val font: LocalLyricsFont,
) {
    private val directory = File(context.filesDir, "backgrounds")
    private val assetSettings = mapOf("background" to "bgImage", "startup" to "bgIntroImage")
    private val validName = Regex("""bg-\d+\.jpg""")

    suspend fun export(settings: Map<String, Any>): Map<EchoBackupAsset, ByteArray> = buildMap {
        for ((role, key) in assetSettings) {
            val name = settings[key] as? String ?: continue
            if (!validName.matches(name)) continue
            val image = File(directory, name)
            if (image.isFile) {
                require(image.length() in 1L..(24L * 1024 * 1024))
                put(EchoBackupAsset(role, "assets/$role.jpg"), image.readBytes())
            }
        }
        font.load()?.let { put(EchoBackupAsset("font", "assets/font.ttf"), it) }
    }

    fun prepare(declared: List<EchoBackupAsset>, contents: Map<String, ByteArray>): PreparedAppearance {
        val images = mutableMapOf<String, ByteArray>()
        var imported: ByteArray? = null
        for (asset in declared) {
            val bytes = contents[asset.entry] ?: continue
            require(asset.entry.startsWith("assets/${asset.role}."))
            try {
                when (asset.role) {
                    "font" -> imported = font.validate(bytes)
                    "background", "startup" -> images[assetSettings.getValue(asset.role)] = files.normalizeBackground(bytes)
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // Invalid artwork must not prevent recovery of playlists and lyrics.
            }
        }
        return PreparedAppearance(images, imported, declared.size - images.size - if (imported == null) 0 else 1)
    }

    suspend fun restore(assets: PreparedAppearance, prefs: MutableMap<String, Any>): Int {
        var skipped = assets.skipped
        for ((key, bytes) in assets.images) {
            try {
                check(directory.isDirectory || directory.mkdirs())
                val file = File.createTempFile("bg-", ".jpg", directory)
                try {
                    check(validName.matches(file.name))
                    file.writeBytes(bytes)
                    prefs[key] = file.name
                } catch (error: Exception) {
                    file.delete()
                    throw error
                }
            } catch (_: Exception) {
                skipped++
            }
        }
        if (assets.font != null) {
            try {
                font.restore(assets.font)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                skipped++
            }
        }
        return skipped
    }
}
