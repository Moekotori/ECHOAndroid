package app.echo.platform

import app.echo.android.data.EchoBackupCodec
import app.echo.android.model.backup.EchoBackupDocument
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.zip.ZipOutputStream
import java.util.zip.ZipEntry
import java.io.PushbackInputStream
import java.util.zip.ZipException
import java.util.zip.ZipInputStream
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

private const val BACKUP_BYTES = 32 * 1024 * 1024
internal const val MAX_FILE_PLAYLISTS = 100
internal const val PLAYLIST_COVER_BYTES = 12 * 1024 * 1024
internal const val PLAYLIST_COVERS_BYTES = 64 * 1024 * 1024
private val playlistCoverName = Regex("""assets/playlist-[0-9]{1,6}\.jpg""")

/** StandardMessageCodec cannot encode arbitrary Number implementations such as JSON BigDecimal. */
internal fun backupSettingValue(value: Any?): Any? = when (value) {
    is String, is Boolean, is Int, is Long -> value
    is Number -> value.toDouble().takeIf { it.isFinite() }
    else -> null
}

internal fun encodeBackupPayload(document: EchoBackupDocument, preferences: Map<String, Any>, filePlaylists: JSONArray,
    clips: JSONArray = JSONArray(), albums: JSONArray = JSONArray(), choices: JSONArray = JSONArray(),
    playlistAppearance: JSONArray = JSONArray()): ByteArray {
    require(filePlaylists.length() <= MAX_FILE_PLAYLISTS)
    val settings = preferences.filterKeys { it != "linkSavedDevices" && !EchoBackupCodec.isForbiddenKey(it) }
    val bytes = JSONObject(EchoBackupCodec.encode(document))
        .put("mobileSettings", JSONObject(settings)).put("mobileFilePlaylists", filePlaylists)
        .put("mobilePlaylistAppearance", playlistAppearance)
        .put("mobileClips", clips).put("mobileAlbums", albums).put("mobileTrackChoices", choices)
        .toString().toByteArray(Charsets.UTF_8)
    require(bytes.size <= BACKUP_BYTES)
    return bytes
}

internal fun decodeBackupPayload(bytes: ByteArray): Pair<EchoBackupDocument, JSONObject> {
    val text = bytes.toString(Charsets.UTF_8).removePrefix("\uFEFF")
    return EchoBackupCodec.decode(text) to JSONObject(text)
}

internal fun writeBackupArchive(output: OutputStream, metadata: ByteArray, assets: Map<String, ByteArray>) {
    ZipOutputStream(output).use { zip ->
        fun write(name: String, bytes: ByteArray) {
            zip.putNextEntry(ZipEntry(name))
            zip.write(bytes)
            zip.closeEntry()
        }
        write("metadata.json", metadata)
        for ((entry, bytes) in assets) write(entry, bytes)
    }
}

internal data class BackupArchive(val metadata: ByteArray, val assets: Map<String, ByteArray>)

/** Single pass over a SAF stream, including non-seekable document providers. */
internal suspend fun readBackupPayload(source: InputStream): ByteArray = readBackupArchive(source).metadata

internal suspend fun readBackupArchive(source: InputStream): BackupArchive {
    val input = PushbackInputStream(source.buffered(), 2)
    val first = input.read()
    val second = input.read()
    if (second >= 0) input.unread(second)
    if (first >= 0) input.unread(first)
    if (first != 0x50 || second != 0x4b) return BackupArchive(readEntry(input, BACKUP_BYTES), emptyMap())
    try {
        ZipInputStream(input).use { archive ->
            val entry = archive.nextEntry
            if (entry?.name != "metadata.json") throw LibraryFailure("backupInvalid", "Missing metadata")
            val metadata = readEntry(archive, BACKUP_BYTES)
            val assets = mutableMapOf<String, ByteArray>()
            // Never create a file using a path supplied by the archive.
            var remaining = 64 * 1024 * 1024
            var coverBudget = PLAYLIST_COVERS_BYTES
            var covers = 0
            var general = 0
            while (true) {
                val next = archive.nextEntry ?: break
                val name = next.name
                require(name !in assets && !next.isDirectory)
                if (playlistCoverName.matches(name)) {
                    require(++covers <= 10_000)
                    val data = readEntry(archive, minOf(PLAYLIST_COVER_BYTES, coverBudget))
                    coverBudget -= data.size
                    assets[name] = data
                    continue
                }
                require(Regex("""assets/(background|startup|font)\.[a-zA-Z0-9]{1,8}""").matches(name))
                require(++general <= 3)
                val maxBytes = if (name.startsWith("assets/font.")) 16 * 1024 * 1024 else 48 * 1024 * 1024
                val data = readEntry(archive, minOf(maxBytes, remaining))
                remaining -= data.size
                assets[name] = data
            }
            return BackupArchive(metadata, assets)
        }
    } catch (_: ZipException) {
        throw LibraryFailure("backupInvalid", "Invalid backup archive")
    }
}

private suspend fun readEntry(input: InputStream, limit: Int): ByteArray {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        currentCoroutineContext().ensureActive()
        val n = input.read(buffer)
        if (n < 0) break
        if (n == 0 || n > limit - out.size()) throw LibraryFailure("backupInvalid", "Invalid metadata size")
        out.write(buffer, 0, n)
    }
    if (out.size() == 0) throw LibraryFailure("backupInvalid", "Empty backup")
    return out.toByteArray()
}
