package app.echo.platform

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibraryFolderRepairEntry
import app.echo.android.data.MediaStoreAudioFolder
import app.echo.android.data.folderRepairTracks
import app.echo.android.data.relinkLibraryFolder
import app.echo.android.data.toEchoTrack
import app.echo.android.model.library.CueSheetPolicy
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal fun folderRepairRelativePath(root: String, folder: String?, fileName: String?): String? {
    val prefix = root.trimEnd('/')
    val name = fileName?.takeIf(::validRepairSegment) ?: return null
    val parts = folder?.trimEnd('/') ?: return null
    return when {
        parts == prefix -> name
        parts.startsWith("$prefix/") -> {
            val tail = parts.removePrefix("$prefix/")
            if (tail.split('/').all(::validRepairSegment)) "$tail/$name" else null
        }
        else -> null
    }
}

private fun validRepairSegment(value: String) = value.isNotBlank() && value != "." && value != ".." &&
    value.none { it == '/' || it == '\\' || it == '\u0000' }

/** Resolves names by walking the chosen SAF tree, including providers with opaque document IDs. */
internal class FolderBatchRepair(context: Context, private val repository: EchoLibraryRepository) {
    private val resolver = context.contentResolver
    private val lock = Mutex()
    private var preview: Preview? = null

    private data class Candidate(val uri: Uri, val size: Long, val modified: Long)
    private data class Preview(
        val token: String,
        val tree: Uri,
        val entries: List<LibraryFolderRepairEntry>,
        val samples: Map<String, Candidate>,
    )

    suspend fun plan(root: String, tree: Uri): Map<String, Any?> = withContext(Dispatchers.IO) {
        lock.withLock {
            preview = null
            val selected = MediaStoreAudioFolder.fromTreeUri(tree)
            if (tree.authority != "com.android.externalstorage.documents" || selected?.treeUri == null) {
                throw LibraryFailure("unsupportedFolder", "Choose a local music folder")
            }
            require(root.length in 1..2048 && root.trimEnd('/').split('/').all(::validRepairSegment))
            val old = repository.folderRepairTracks(root)
            val targets = old.mapNotNull { row ->
                val path = folderRepairRelativePath(root, row.relativePath, row.fileName) ?: return@mapNotNull null
                row to path
            }
            val conflicting = targets.groupBy({ it.second }, { CueSheetPolicy.playbackUri(it.first.contentUri) })
                .filterValues { it.distinct().size > 1 }.keys
            val files = files(tree, targets.mapTo(hashSetOf()) { it.second })
            val resolved = targets.mapNotNull { (row, path) ->
                if (path in conflicting) return@mapNotNull null
                val file = files[path]?.takeIf { it.size > 0 && it.size == row.sizeBytes } ?: return@mapNotNull null
                val parent = listOf(selected.relativePathPrefix.trim('/'), path.substringBeforeLast('/', ""))
                    .filter(String::isNotEmpty).joinToString("/")
                val candidate = row.toEchoTrack().copy(uri = file.uri.toString(), dateModifiedSeconds = file.modified)
                val entry = LibraryFolderRepairEntry(row, candidate, if (parent.isEmpty()) "" else "$parent/", path.substringAfterLast('/'))
                path to entry
            }.sortedBy { it.first }
            val token = UUID.randomUUID().toString()
            val paths = resolved.mapTo(hashSetOf()) { it.first }
            preview = Preview(token, tree, resolved.map { it.second }, files.filterKeys { it in paths })
            mapOf("token" to token, "oldFolder" to root, "newFolder" to selected.displayName,
                "matched" to resolved.size, "missing" to old.size - resolved.size,
                "samples" to resolved.map { it.first }.distinct().take(20))
        }
    }

    suspend fun apply(token: String): Int = withContext(Dispatchers.IO) {
        lock.withLock {
            val plan = preview?.takeIf { it.token == token && it.entries.isNotEmpty() }
                ?: throw LibraryFailure("staleFolder", "Preview the folder again")
            if (files(plan.tree, plan.samples.keys) != plan.samples) {
                throw LibraryFailure("staleFolder", "The files changed after the preview")
            }
            val mode = Intent.FLAG_GRANT_READ_URI_PERMISSION
            val acquired = resolver.persistedUriPermissions.none { it.uri == plan.tree && it.isReadPermission }
            if (acquired) resolver.takePersistableUriPermission(plan.tree, mode)
            var committed = false
            try {
                withContext(NonCancellable) {
                    repository.relinkLibraryFolder(plan.entries)
                    committed = true
                    preview = null
                }
            } catch (error: Exception) {
                if (acquired && !committed) runCatching { resolver.releasePersistableUriPermission(plan.tree, mode) }
                throw error
            }
            plan.entries.size
        }
    }

    private suspend fun files(tree: Uri, wanted: Set<String>): Map<String, Candidate> {
        if (wanted.isEmpty()) return emptyMap()
        val folders = buildSet {
            for (path in wanted) {
                var parent = path.substringBeforeLast('/', "")
                while (parent.isNotEmpty() && add(parent)) parent = parent.substringBeforeLast('/', "")
            }
        }
        val results = mutableMapOf<String, Candidate>()
        val ambiguous = mutableSetOf<String>()
        val pending = ArrayDeque<Pair<String, String>>()
        pending.add("" to DocumentsContract.getTreeDocumentId(tree))
        val visited = hashSetOf<String>()
        val columns = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED)
        val job = currentCoroutineContext()
        while (pending.isNotEmpty()) {
            job.ensureActive()
            val (relative, id) = pending.removeFirst()
            if (!visited.add(id)) continue
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            resolver.query(children, columns, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    job.ensureActive()
                    val name = cursor.getString(1)?.takeIf(::validRepairSegment) ?: continue
                    val path = if (relative.isEmpty()) name else "$relative/$name"
                    if (cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (path in folders) pending.add(path to cursor.getString(0))
                    } else if (path in wanted) {
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0))
                        val candidate = Candidate(uri, cursor.getLong(3), cursor.getLong(4) / 1_000)
                        if (results.putIfAbsent(path, candidate) != null) ambiguous += path
                    }
                }
            } ?: throw LibraryFailure("folderPermission", "The directory is unreadable")
        }
        return results - ambiguous
    }
}
