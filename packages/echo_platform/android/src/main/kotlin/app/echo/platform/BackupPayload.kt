package app.echo.platform

import app.echo.android.data.EchoBackupCodec
import app.echo.android.model.backup.EchoBackupDocument
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.PushbackInputStream
import java.util.zip.ZipException
import java.util.zip.ZipInputStream
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

private const val BACKUP_BYTES = 32 * 1024 * 1024
internal const val MAX_FILE_PLAYLISTS = 100

internal fun encodeBackupPayload(document: EchoBackupDocument, preferences: Map<String, Any>, filePlaylists: JSONArray): ByteArray {
    require(filePlaylists.length() <= MAX_FILE_PLAYLISTS)
    val settings = preferences.filterKeys { it != "linkSavedDevices" && !EchoBackupCodec.isForbiddenKey(it) }
    val bytes = JSONObject(EchoBackupCodec.encode(document))
        .put("mobileSettings", JSONObject(settings)).put("mobileFilePlaylists", filePlaylists)
        .toString().toByteArray(Charsets.UTF_8)
    require(bytes.size <= BACKUP_BYTES)
    return bytes
}

internal fun decodeBackupPayload(bytes: ByteArray): Pair<EchoBackupDocument, JSONObject> {
    val text = bytes.toString(Charsets.UTF_8).removePrefix("\uFEFF")
    return EchoBackupCodec.decode(text) to JSONObject(text)
}

/** Single pass over a SAF stream, including cloud providers without mark/reset. */
internal suspend fun readBackupPayload(source: InputStream): ByteArray {
    val input = PushbackInputStream(source.buffered(), 2)
    val first = input.read()
    val second = input.read()
    if (second >= 0) input.unread(second)
    if (first >= 0) input.unread(first)
    if (first != 0x50 || second != 0x4b) return readMetadata(input)
    try {
        ZipInputStream(input).use { archive ->
            val entry = archive.nextEntry
            if (entry?.name != "metadata.json") throw LibraryFailure("backupInvalid", "Missing metadata")
            return readMetadata(archive)
        }
    } catch (_: ZipException) {
        throw LibraryFailure("backupInvalid", "Invalid backup archive")
    }
}

private suspend fun readMetadata(input: InputStream): ByteArray {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        currentCoroutineContext().ensureActive()
        val n = input.read(buffer)
        if (n < 0) break
        if (n == 0 || n > BACKUP_BYTES - out.size()) throw LibraryFailure("backupInvalid", "Invalid metadata size")
        out.write(buffer, 0, n)
    }
    if (out.size() == 0) throw LibraryFailure("backupInvalid", "Empty backup")
    return out.toByteArray()
}
