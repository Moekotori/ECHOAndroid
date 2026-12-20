package app.echo.platform

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.FilePlaylistStore
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.model.library.LibrarySource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

internal data class FileRef(val original: Uri, val name: String?, val size: Long)
internal data class FileListBackup(val name: String, val files: List<FileRef>)
internal data class FileMatch(val uri: Uri, val tree: Uri? = null)
internal data class FilePreview(
    val lists: List<FileListBackup>,
    val matches: Map<FileRef, FileMatch>,
) {
    val missing get() = lists.sumOf { list -> list.files.count { it !in matches } }
    val restorable get() = lists.count { it.files.isEmpty() || it.files.any(matches::containsKey) }
}

internal data class RestoredFileList(val name: String, val tracks: List<LibraryTrackEntity>, val total: Int)

internal class BackupFileLists(
    private val resolver: ContentResolver,
    private val database: EchoLibraryDatabase,
    private val store: FilePlaylistStore,
) {
    suspend fun export(): JSONArray {
        val playlists = database.playlistDao().getPlaylistsBySource(LibrarySource.FilePlaylist.id)
        require(playlists.size <= MAX_FILE_PLAYLISTS)
        return JSONArray(playlists.map { list ->
            val tracks = store.readOrdered(list.id)
            JSONObject().put("name", list.name)
                .put("documents", JSONArray(tracks.map { it.contentUri }))
                .put("details", JSONArray(tracks.map { JSONObject().putOpt("name", it.fileName).put("size", it.sizeBytes) }))
        })
    }

    suspend fun preview(payload: JSONObject): FilePreview {
        val input = payload.optJSONArray("mobileFilePlaylists") ?: JSONArray()
        require(input.length() <= MAX_FILE_PLAYLISTS)
        val lists = List(input.length()) { index ->
            val row = input.getJSONObject(index)
            val docs = row.getJSONArray("documents")
            val details = row.optJSONArray("details")
            require(docs.length() <= FilePlaylistStore.MaxEntries)
            val title = row.getString("name")
            require(title.isNotBlank() && title.length <= 512)
            FileListBackup(title, List(docs.length()) { i ->
                val info = details?.getJSONObject(i)
                val source = docs.getString(i)
                require(source.length in 1..8192)
                FileRef(Uri.parse(source), info?.optString("name")?.takeIf(String::isNotBlank), info?.optLong("size") ?: 0)
            })
        }
        val matches = mutableMapOf<FileRef, FileMatch>()
        for (ref in lists.flatMap { it.files }.distinct()) {
            currentCoroutineContext().ensureActive()
            if (readable(ref, ref.original)) matches[ref] = FileMatch(ref.original)
        }
        return FilePreview(lists, matches)
    }

    private fun readable(ref: FileRef, uri: Uri): Boolean {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return false
        return try {
            if (ref.size > 0 || ref.name != null) {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                    if (!c.moveToFirst()) return false
                    if (ref.name != null && ref.name != c.getString(0)) return false
                    if (ref.size > 0 && c.getLong(1) != ref.size) return false
                } ?: return false
            }
            resolver.openFileDescriptor(uri, "r")?.use { true } ?: false
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            false
        }
    }

    /** Old URI-only backups need the same provider and document ID. Never guess by filename alone. */
    suspend fun relink(plan: FilePreview, tree: Uri): FilePreview {
        val missing = plan.lists.flatMap { it.files }.distinct().filterNot(plan.matches::containsKey)
        if (missing.isEmpty()) return plan
        val wanted = missing.mapNotNull { it.name }.toSet()
        val candidates = store.folderUris(tree)
        val byId = candidates.associateBy { DocumentsContract.getDocumentId(it) }
        val byName = mutableMapOf<Pair<String, Long>, MutableList<Uri>>()
        for (uri in candidates) {
            currentCoroutineContext().ensureActive()
            if (wanted.isEmpty()) break
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst() && c.getString(0) in wanted && c.getLong(1) > 0) {
                    byName.getOrPut(c.getString(0) to c.getLong(1)) { mutableListOf() }.add(uri)
                }
            }
        }
        val matches = plan.matches.toMutableMap()
        val unique = missing.groupingBy { it.name to it.size }.eachCount()
        val used = matches.values.mapTo(mutableSetOf()) { it.uri }
        for (ref in missing) {
            val key = ref.name to ref.size
            val name = ref.name
            val exact = if (tree.authority == ref.original.authority) {
                runCatching { DocumentsContract.getDocumentId(ref.original) }.getOrNull()?.let(byId::get)
            } else null
            val candidate = exact ?: if (name != null && ref.size > 0 && unique[key] == 1) {
                byName[name to ref.size]?.singleOrNull()
            } else null
            if (candidate != null && candidate !in used && readable(ref, candidate)) {
                matches[ref] = FileMatch(candidate, tree)
                used.add(candidate)
            }
        }
        return plan.copy(matches = matches)
    }

    suspend fun read(plan: FilePreview): List<RestoredFileList> = plan.lists.map { list ->
        val uris = list.files.mapNotNull { ref -> plan.matches[ref]?.uri?.takeIf { readable(ref, it) } }
        val tracks = if (uris.isEmpty()) emptyList() else try {
            store.readFiles(uris)
        } catch (_: IllegalArgumentException) {
            emptyList()
        }
        RestoredFileList(list.name, tracks, list.files.size)
    }

    suspend fun <T> withGrants(plan: FilePreview, lists: List<RestoredFileList>, write: suspend () -> T): T {
        val used = lists.flatMap { it.tracks }.mapTo(hashSetOf()) { it.contentUri }
        val trees = plan.matches.values.filter { it.uri.toString() in used }.mapNotNull { it.tree }.distinct()
        val persisted = resolver.persistedUriPermissions.filter { it.isReadPermission }.map { it.uri }.toSet()
        val acquired = mutableListOf<Uri>()
        val mode = Intent.FLAG_GRANT_READ_URI_PERMISSION
        try {
            for (tree in trees.filterNot(persisted::contains)) {
                resolver.takePersistableUriPermission(tree, mode)
                acquired += tree
            }
            return write()
        } catch (error: Exception) {
            acquired.forEach { runCatching { resolver.releasePersistableUriPermission(it, mode) } }
            throw error
        }
    }
}
