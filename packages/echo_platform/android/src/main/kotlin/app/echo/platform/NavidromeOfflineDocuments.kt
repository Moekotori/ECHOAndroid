package app.echo.platform

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract as Documents
import android.provider.DocumentsContract.Document
import android.util.AtomicFile
import java.io.File
import java.io.OutputStream
import org.json.JSONObject

internal class NavidromeOfflineDocuments(private val resolver: ContentResolver) {
    fun folder(source: File): Uri? = read(File(source, ".destination"))?.optString("tree")
        ?.takeIf(String::isNotEmpty)?.let(Uri::parse)

    fun select(source: File, tree: Uri?) {
        val setting = AtomicFile(File(source, ".destination"))
        if (tree == null) {
            setting.delete()
            return
        }
        val root = document(tree, Documents.getTreeDocumentId(tree))
        if (!granted(tree, writable = true) || info(root)?.let { row ->
                row.mime == Document.MIME_TYPE_DIR && row.flags and Document.FLAG_DIR_SUPPORTS_CREATE != 0
            } != true) throw CloudFailure("navidromeOfflineFolder")
        write(setting, JSONObject().put("tree", tree.toString()))
    }

    fun label(source: File): String? = folder(source)?.let { tree ->
        val id = Documents.getTreeDocumentId(tree)
        runCatching { info(document(tree, id))?.name }.getOrNull() ?: id
    }

    fun readAudio(entry: File, verify: Boolean): Uri? {
        val pointer = read(File(entry, "audio.json")) ?: return null
        val tree = Uri.parse(pointer.getString("tree"))
        val uri = Uri.parse(pointer.getString("audio"))
        if (!granted(tree, writable = false)) return null
        if (verify && info(uri)?.size?.let { it == 0L || (it > 0L && it != pointer.getLong("bytes")) } != false) return null
        return uri
    }

    fun size(entry: File): Long = read(File(entry, "audio.json"))?.optLong("bytes") ?: 0L

    fun begin(tree: Uri, source: String, mime: String, name: String): Uri {
        if (!granted(tree, writable = true)) throw CloudFailure("navidromeOfflineFolder")
        val root = document(tree, Documents.getTreeDocumentId(tree))
        val label = "ECHO Offline ${source.removePrefix("navidrome-").take(8)}"
        val children = Documents.buildChildDocumentsUriUsingTree(tree, Documents.getTreeDocumentId(tree))
        val existing = resolver.query(children, arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE), null, null, null)?.use { cursor ->
            var id: String? = null
            while (cursor.moveToNext()) {
                if (cursor.getString(1) == label && cursor.getString(2) == Document.MIME_TYPE_DIR) {
                    id = cursor.getString(0)
                    break
                }
            }
            id?.let { document(tree, it) }
        }
        val directory = existing ?: Documents.createDocument(resolver, root, Document.MIME_TYPE_DIR, label)
            ?: throw CloudFailure("navidromeOfflineFolder")
        return Documents.createDocument(resolver, directory, mime, name) ?: throw CloudFailure("navidromeOfflineFolder")
    }

    fun output(uri: Uri): OutputStream = resolver.openOutputStream(uri, "wt") ?: throw CloudFailure("navidromeOfflineFolder")

    fun finish(entry: File, tree: Uri, uri: Uri, bytes: Long) {
        write(AtomicFile(File(entry, "audio.json")), JSONObject().put("tree", tree.toString())
            .put("audio", uri.toString()).put("bytes", bytes))
    }

    fun remove(entry: File) {
        val address = read(File(entry, "audio.json"))?.optString("audio").orEmpty()
        if (address.isNotEmpty()) discard(Uri.parse(address), required = true)
    }

    fun discard(uri: Uri, required: Boolean = false) {
        try {
            if (info(uri) != null && !Documents.deleteDocument(resolver, uri)) throw CloudFailure("saveFailed")
        } catch (error: Exception) {
            if (required) throw CloudFailure("navidromeOfflineFolder")
        }
    }

    private fun document(tree: Uri, id: String) = Documents.buildDocumentUriUsingTree(tree, id)

    private fun granted(tree: Uri, writable: Boolean) = resolver.persistedUriPermissions.any {
        it.uri == tree && it.isReadPermission && (!writable || it.isWritePermission)
    }

    private class Info(val name: String, val mime: String, val size: Long, val flags: Int)

    private fun info(uri: Uri): Info? = resolver.query(uri, projection, null, null, null)?.use { cursor ->
        if (!cursor.moveToFirst()) null else Info(cursor.getString(0).orEmpty(), cursor.getString(1).orEmpty(),
            if (cursor.isNull(2)) -1 else cursor.getLong(2), cursor.getInt(3))
    }

    companion object {
        private val projection = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_FLAGS)

        fun read(path: File): JSONObject? = if (!path.isFile) null else
            AtomicFile(path).openRead().bufferedReader().use { JSONObject(it.readText()) }

        fun write(file: AtomicFile, data: JSONObject) {
            val output = file.startWrite()
            try {
                output.write(data.toString().toByteArray(Charsets.UTF_8))
                file.finishWrite(output)
            } catch (error: Exception) {
                file.failWrite(output)
                throw error
            }
        }
    }
}
