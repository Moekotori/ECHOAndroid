package app.echo.platform

import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import app.echo.android.data.CueSheetParser
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.model.library.CueSheet
import app.echo.android.model.library.CueSheetPolicy
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** An explicit assignment applies to one physical library item. It cannot grant access to FILE paths. */
internal class CueAssociations(context: Context) {
    private val resolver = context.contentResolver
    private val directory = File(context.filesDir, "assigned-cue")
    private val names by lazy { directory.list().orEmpty().mapTo(mutableSetOf()) { it.removeSuffix(".bak") } }
    private data class Pending(val key: String, val token: String, val bytes: ByteArray)
    @Volatile private var pending: Pending? = null

    private fun key(id: String, name: String) = UUID.nameUUIDFromBytes(
        (CueSheetPolicy.baseTrackId(id) + "\u0000" + name).toByteArray(Charsets.UTF_8)).toString()

    @Synchronized fun find(id: String, name: String?): CueSheet? {
        if (name == null || names.isEmpty()) return null
        val file = key(id, name)
        if (file !in names) return null
        return try { assign(AtomicFile(File(directory, file)).readFully(), name) }
        catch (_: java.io.IOException) { null }
    }

    suspend fun preview(row: LibraryTrackEntity, uri: Uri): Map<String, Any> = withContext(Dispatchers.IO) {
        val name = requireNotNull(row.fileName)
        val bytes = requireNotNull(resolver.openInputStream(uri)).use { input ->
            val buffer = ByteArray(8192)
            val output = ByteArrayOutputStream()
            while (true) {
                val n = input.read(buffer)
                if (n <= 0) break
                require(output.size() + n <= CueSheetPolicy.MaxCueBytes)
                output.write(buffer, 0, n)
            }
            output.toByteArray()
        }
        val sheet = requireNotNull(assign(bytes, name))
        if (!CueSheetPolicy.isCueTrackId(row.id) && row.durationMs > 0) {
            require(sheet.tracks.last().startMs < row.durationMs)
        }
        val token = UUID.randomUUID().toString()
        pending = Pending(key(row.id, name), token, bytes)
        mapOf("token" to token, "audio" to name, "tracks" to sheet.tracks.map { "${it.number}. ${it.title}" })
    }

    @Synchronized fun save(row: LibraryTrackEntity, token: String?) {
        val id = key(row.id, requireNotNull(row.fileName))
        val file = AtomicFile(File(directory, id))
        if (token == null) {
            require(id in names)
            file.delete()
            names.remove(id)
        } else {
            val choice = requireNotNull(pending)
            require(choice.key == id && choice.token == token)
            check(directory.isDirectory || directory.mkdirs())
            val out = file.startWrite()
            try {
                out.write(choice.bytes)
                file.finishWrite(out)
                names.add(id)
            } catch (error: Exception) {
                file.failWrite(out)
                throw error
            }
        }
        pending = null
    }

    companion object {
        internal fun assign(bytes: ByteArray, name: String): CueSheet? {
            val sheet = CueSheetParser.parse(bytes) ?: return null
            if (sheet.tracks.map { it.fileName }.distinct().size != 1 ||
                sheet.tracks.any { it.cdImagePcm != null } ||
                sheet.tracks.zipWithNext().any { (a,b) -> a.startMs >= b.startMs }) return null
            return sheet.copy(fileName = name, tracks = sheet.tracks.map { it.copy(fileName = name) })
        }
    }
}
