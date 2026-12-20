package app.echo.platform

import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import app.echo.android.data.EchoSettingsStore
import app.echo.android.model.settings.EchoFontFamilyMode
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal class LocalLyricsFont(private val context: Context, private val settings: EchoSettingsStore) {
    private val file = AtomicFile(File(context.filesDir, "lyrics-font"))
    private val prefs = context.getSharedPreferences("echo_mobile_lyrics", Context.MODE_PRIVATE)
    private val changes = Mutex()

    suspend fun load(): ByteArray? = withContext(Dispatchers.IO) {
        changes.withLock {
            try {
                return@withLock file.openRead().use(::readFont)
            } catch (_: FileNotFoundException) {
                // A previous installation may still have the Android player's font URI.
            }
            if (prefs.getBoolean("useStyleFont", false)) return@withLock null
            val legacy = settings.appSettings.first()
            val uri = legacy.importedFontUri?.takeIf { legacy.lyricsFontFamily == EchoFontFamilyMode.Imported }
                ?: return@withLock null
            readPicked(Uri.parse(uri)).also(::save)
        }
    }

    suspend fun pick(uri: Uri): ByteArray = withContext(Dispatchers.IO) {
        changes.withLock { readPicked(uri).also(::save) }
    }

    fun validate(bytes: ByteArray): ByteArray = readFont(bytes.inputStream())

    suspend fun restore(bytes: ByteArray) = withContext(Dispatchers.IO) {
        changes.withLock { save(bytes) }
    }

    suspend fun reset() = withContext(Dispatchers.IO) {
        changes.withLock {
            check(prefs.edit().putBoolean("useStyleFont", true).commit())
            file.delete()
        }
    }

    private fun readPicked(uri: Uri): ByteArray = context.contentResolver.openInputStream(uri)
        ?.use(::readFont) ?: throw LibraryFailure("invalidFont", "Cannot open the font file")

    private fun readFont(input: InputStream): ByteArray {
        val bytes = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count == 0 || bytes.size() + count > 16 * 1024 * 1024) {
                throw LibraryFailure("invalidFont", "Font exceeds 16 MiB")
            }
            bytes.write(buffer, 0, count)
        }
        return bytes.toByteArray().also {
            val header = it.take(4).toByteArray().toString(Charsets.ISO_8859_1)
            if (it.size < 12 || header !in setOf("\u0000\u0001\u0000\u0000", "OTTO", "true", "ttcf")) {
                throw LibraryFailure("invalidFont", "Choose a TrueType or OpenType font")
            }
        }
    }

    private fun save(bytes: ByteArray) {
        val output = file.startWrite()
        try {
            output.write(bytes)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
    }
}
