package app.echo.platform

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.FilePlaylistStore
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.LibraryPlaylistEntity
import app.echo.android.model.library.LibrarySource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

internal data class FileRef(val original: Uri, val name: String?, val size: Long)
internal data class FileListBackup(val name: String, val files: List<FileRef>, val sourceId: String? = null)
internal data class FileDestination(
    val target: LibraryPlaylistEntity?, val createId: String?, val separate: Boolean, val skip: Boolean,
)
internal data class FileMatch(val uri: Uri, val tree: Uri? = null)
internal data class FilePreview(
    val lists: List<FileListBackup>,
    val matches: Map<FileRef, FileMatch>,
    val destinations: List<FileDestination>,
) {
    val missing get() = lists.sumOf { list -> list.files.count { it !in matches } }
    val restorable get() = destinations.count { !it.skip }
    val separate get() = destinations.count { it.separate && !it.skip }
    val skipped get() = destinations.count { it.skip }
}

internal data class RestoredFileList(val name: String, val tracks: List<LibraryTrackEntity>, val total: Int,
    val destination: FileDestination, val index: Int)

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
            JSONObject().put("name", list.name).put("sourceId", list.id)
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
            }, row.optString("sourceId").takeIf { it.matches(Regex("files:[a-fA-F0-9-]{36}")) })
        }
        val matches = mutableMapOf<FileRef, FileMatch>()
        for (ref in lists.flatMap { it.files }.distinct()) {
            currentCoroutineContext().ensureActive()
            if (readable(ref, ref.original)) matches[ref] = FileMatch(ref.original)
        }
        return plan(lists, matches)
    }

    /** One target per source, even when names collide. Older archives have no source ID. */
    internal suspend fun plan(lists: List<FileListBackup>, matches: Map<FileRef, FileMatch>): FilePreview {
        val existing = database.playlistDao().getPlaylistsBySource(LibrarySource.FilePlaylist.id)
        val byId = existing.associateBy { it.id }
        val names = lists.groupingBy { it.name.trim().lowercase() }.eachCount()
        val identities = lists.mapNotNull { it.sourceId }.groupingBy { it }.eachCount()
        val claimed = mutableSetOf<String>()
        val cache = mutableMapOf<String, List<String>>()
        suspend fun uris(row: LibraryPlaylistEntity) = cache.getOrPut(row.id) {
            store.readOrdered(row.id).map { it.contentUri }
        }
        var slots = MAX_FILE_PLAYLISTS - existing.size
        val destinations = lists.map { list ->
            val incoming = list.files.mapNotNull { matches[it]?.uri?.toString() }.distinct()
            val id = list.sourceId?.takeIf { identities[it] == 1 }
            val sameName = existing.filter { it.name.equals(list.name.trim(), true) }
            val available = sameName.filter { it.id !in claimed && it.id !in identities }
            val exact = available.firstOrNull { uris(it) == incoming }
            var target = byId[id] ?: exact ?: available.singleOrNull()?.takeIf {
                id == null && names[list.name.trim().lowercase()] == 1 && sameName.size == 1
            }
            if (target != null && (incoming + uris(target)).distinct().size > FilePlaylistStore.MaxEntries) {
                target = exact
            }
            val skip = (list.files.isNotEmpty() && incoming.isEmpty()) || (target == null && slots <= 0)
            if (!skip) {
                if (target == null) slots-- else claimed.add(target.id)
            }
            FileDestination(target, id?.takeIf { target == null && it !in byId }, target == null && sameName.isNotEmpty(), skip)
        }
        return FilePreview(lists, matches, destinations)
    }

    suspend fun checkCurrent(preview: FilePreview) {
        if (plan(preview.lists, preview.matches).destinations != preview.destinations) {
            throw LibraryFailure("backupChanged", "File playlists changed since preview")
        }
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
        return plan(plan.lists, matches)
    }

    suspend fun read(plan: FilePreview): List<RestoredFileList> = plan.lists.mapIndexedNotNull { index, list ->
        val destination = plan.destinations[index]
        if (destination.skip) return@mapIndexedNotNull null
        val uris = list.files.mapNotNull { ref -> plan.matches[ref]?.uri?.takeIf { readable(ref, it) } }
        val tracks = if (uris.isEmpty()) emptyList() else try {
            store.readFiles(uris)
        } catch (_: IllegalArgumentException) {
            emptyList()
        }
        RestoredFileList(list.name, tracks, list.files.size, destination, index)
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
