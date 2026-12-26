package app.echo.platform

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.util.AtomicFile
import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.lyrics.LyricsSidecarDiscovery
import app.echo.android.lyrics.LyricsSidecarFiles
import java.io.File
import java.text.Normalizer
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** A separate read-only SAF grant. Build once, retain duplicate names as ambiguous. */
internal class LocalLyricsFolder(context: Context) {
    private val resolver = context.contentResolver
    private val file = AtomicFile(File(context.filesDir, "lyric-folder-v1.json"))
    private val guard = Mutex()
    private data class Catalog(val root: Uri, val files: Map<String, Uri>, val stems: Map<String, Set<String>>)
    @Volatile private var current: Catalog? = null
    @Volatile private var loaded = false
    private val separators = Regex("""[\s._-]+""")
    private val number = Regex("""^\d{1,3}(?:[.-] *| +(?:[-.] *)?)""")
    private val regional = Regex("""(?i)[._-][a-z]{2,3}[-_][a-z0-9]{2,8}$""")
    private val suffixes = EchoLyricsParser.fileExtensions.sortedByDescending { it.length }

    private fun key(name: String) = Normalizer.normalize(name, Normalizer.Form.NFC)
        .lowercase(Locale.ROOT).replace(separators, "")

    private fun catalog(root: Uri, names: JSONObject): Catalog {
        val files = mutableMapOf<String, Uri>()
        val stems = mutableMapOf<String, MutableSet<String>>()
        for (name in names.keys()) {
            val suffix = suffixes.firstOrNull { name.endsWith(it, true) } ?: continue
            val stem = name.dropLast(suffix.length)
            val base = stem.replace(number, "")
            for (value in setOf(stem, base)) {
                stems.getOrPut(key(value)) { mutableSetOf() }.add(name)
                for (candidate in listOf(value.substringBeforeLast('.'), value.substringBeforeLast('-'),
                    value.substringBeforeLast('_'), value.replace(regional, ""))) {
                    if (candidate != value) stems.getOrPut(key(candidate)) { mutableSetOf() }.add(name)
                }
            }
            files[name] = DocumentsContract.buildDocumentUriUsingTree(root, names.getString(name))
        }
        return Catalog(root, files, stems)
    }

    @Synchronized private fun get(): Catalog? {
        if (!loaded) {
            current = runCatching {
                val json = JSONObject(String(file.readFully(), Charsets.UTF_8))
                catalog(Uri.parse(json.getString("root")), json.getJSONObject("names"))
            }.getOrNull()
            loaded = true
        }
        return current
    }

    fun matches(candidates: List<String>, names: List<String>): Pair<Map<String, Uri>, List<LyricsSidecarFiles>>? {
        val data = get() ?: return null
        val relevant = names.flatMap { data.stems[key(it)].orEmpty() }.distinct()
        if (relevant.isEmpty() || relevant.size > 512) return null
        val matched = LyricsSidecarDiscovery.discover(candidates, relevant)
        fun path(name: String) = "@lyrics/$name"
        return relevant.associate { path(it) to data.files.getValue(it) } to matched.map {
            it.copy(primary = path(it.primary), translation = it.translation?.let(::path),
                romanization = it.romanization?.let(::path), translations = it.translations.mapValues { e -> path(e.value) })
        }
    }

    suspend fun update(action: String, uri: Uri? = null, flags: Int = 0): Int = withContext(Dispatchers.IO) {
        guard.withLock {
            if (action == "status") return@withLock get()?.files?.size ?: -1
            if (action == "clear") {
                file.delete()
                current = null
                loaded = true
                return@withLock -1
            }
            require(action == "choose" || action == "refresh")
            val root = uri ?: get()?.root ?: return@withLock -1
            if (uri != null) {
                require(flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
                resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val pending = ArrayDeque<String>()
            pending.add(DocumentsContract.getTreeDocumentId(root))
            val seen = mutableSetOf<String>()
            val unique = mutableMapOf<String, Pair<String, String>?>()
            val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
            var visited = 0
            while (pending.isNotEmpty()) {
                val parent = pending.removeFirst()
                if (!seen.add(parent)) continue
                if (seen.size > 1024) throw LibraryFailure("directoryTooLarge", "Too many lyric folders")
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(root, parent)
                val cursor = resolver.query(children, columns, null, null, null)
                    ?: throw LibraryFailure("folderPermission", "Cannot read the lyrics folder")
                cursor.use {
                    while (it.moveToNext()) {
                        currentCoroutineContext().ensureActive()
                        if (++visited > 40000) throw LibraryFailure("directoryTooLarge", "Too many lyric files")
                        val id = it.getString(0) ?: continue
                        if (it.getString(2) == Document.MIME_TYPE_DIR) { pending.add(id); continue }
                        val name = it.getString(1) ?: continue
                        if (name.length !in 1..480 || name.any { c -> c == '/' || c == '\\' || c.isISOControl() } ||
                            suffixes.none { ext -> name.endsWith(ext, true) }) continue
                        val lower = name.lowercase(Locale.ROOT)
                        unique[lower] = if (lower in unique) null else name to id
                    }
                }
            }
            val names = JSONObject()
            unique.values.filterNotNull().forEach { (name, id) -> names.put(name, id) }
            val bytes = JSONObject().put("root", root.toString()).put("names", names).toString().toByteArray()
            require(bytes.size <= 8 * 1024 * 1024)
            val next = catalog(root, names)
            val output = file.startWrite()
            try { output.write(bytes); file.finishWrite(output) }
            catch (error: Throwable) { file.failWrite(output); throw error }
            current = next
            loaded = true
            next.files.size
        }
    }
}
