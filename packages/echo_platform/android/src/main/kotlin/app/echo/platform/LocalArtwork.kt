package app.echo.platform

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.lyrics.LyricsSidecarLocation
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.playback.EchoPlaybackArtwork
import kotlinx.coroutines.CancellationException

internal fun localArtworkNames(fileName: String?): List<String> {
    val name = fileName?.takeIf { it.isNotBlank() && '/' !in it && '\\' !in it && '\u0000' !in it }
        ?: return emptyList()
    val base = name.substringBeforeLast('.')
    if (base.isBlank() || base == "." || base == "..") return emptyList()
    return listOf(base, name).distinct().flatMap { stem ->
        listOf("$stem.jpg", "$stem.jpeg", "$stem.png", "$stem.webp")
    }
}

internal fun localArtworkTrack(id: String?) =
    id?.startsWith("mediastore:") == true || id?.startsWith("saf:") == true

/** Look up only a requested local thumbnail. The scanner's bounded cache may be full or pruned. */
internal class LocalArtwork(private val context: Context) {
    private val resolver = context.contentResolver

    fun load(track: LibraryTrackEntity, edge: Int): Bitmap? {
        val stored = track.artworkUri?.takeIf { it.startsWith("file:") || it.startsWith("content:") }
        val systemAlbum = stored?.takeIf { it.startsWith("content://media/") && "/audio/albumart/" in it }
        val audio = CueSheetPolicy.playbackUri(track.contentUri)
        // Explicit artwork is authoritative. MediaStore album-art URIs can be missing or shared.
        EchoPlaybackArtwork.load(context, stored?.takeUnless { it == systemAlbum }, audio, edge)
            ?.let { return it }
        val names = localArtworkNames(track.fileName)
        if (names.isNotEmpty()) {
            val uri = Uri.parse(audio)
            val location = LyricsSidecarLocation.fromLibraryFolder(track.relativePath)
            if (uri.authority == MediaStore.AUTHORITY && location != null && Build.VERSION.SDK_INT >= 29) {
                val photos = safely {
                    val collection = MediaStore.Images.Media.getContentUri(location.volumeName)
                    val where = "relative_path = ? AND _display_name COLLATE NOCASE IN (${names.joinToString { "?" }})"
                    resolver.query(collection, arrayOf("_id", "_display_name"), where,
                        (listOf(location.relativePath) + names).toTypedArray(), null)?.use { cursor ->
                        buildMap {
                            while (cursor.moveToNext() && size < names.size) {
                                val name = cursor.getString(1) ?: continue
                                put(name.lowercase(), Uri.withAppendedPath(collection, cursor.getLong(0).toString()))
                            }
                        }
                    }
                }
                names.firstNotNullOfOrNull { name ->
                    photos?.get(name.lowercase())?.let { EchoPlaybackArtwork.load(context, it.toString(), null, edge) }
                }?.let { return it }
            }
            // Scoped storage often hides sibling images from MediaStore. Reuse only a
            // persisted external-storage grant which covers this exact audio directory.
            safely { treeFolder(uri, location) }?.let { (tree, folder) ->
                for (name in names) {
                    val sibling = DocumentsContract.buildDocumentUriUsingTree(tree, "$folder/$name")
                    EchoPlaybackArtwork.load(context, sibling.toString(), null, edge)?.let { return it }
                }
            }
        }
        return systemAlbum?.let { EchoPlaybackArtwork.load(context, it, null, edge) }
    }

    private fun treeFolder(audio: Uri, location: LyricsSidecarLocation?): Pair<Uri, String>? {
        val authority = "com.android.externalstorage.documents"
        if (audio.authority == authority && DocumentsContract.isTreeUri(audio)) {
            val id = DocumentsContract.getDocumentId(audio)
            val folder = id.substringBeforeLast('/', "")
            if (folder.isNotEmpty() && isArtworkFolder(DocumentsContract.getTreeDocumentId(audio), folder)) {
                return audio to folder
            }
        }
        if (audio.authority != MediaStore.AUTHORITY || location == null) return null
        val volume = if (location.volumeName == "external_primary") "primary" else location.volumeName
        val folder = "$volume:${location.relativePath.trim('/')}"
        for (permission in resolver.persistedUriPermissions) {
            val tree = permission.uri
            if (!permission.isReadPermission || tree.authority != authority || !DocumentsContract.isTreeUri(tree)) continue
            val root = DocumentsContract.getTreeDocumentId(tree)
            if (isArtworkFolder(root, folder)) return tree to (root.substringBefore(':') + ":" + folder.substringAfter(':'))
        }
        return null
    }

    private inline fun <T> safely(block: () -> T?): T? = try {
        block()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        null
    }
}

internal fun isArtworkFolder(root: String, directory: String): Boolean {
    if (':' !in root || !root.substringBefore(':').equals(directory.substringBefore(':'), true)) return false
    val path = directory.substringAfter(':')
    if (path.split('/').any { it.isEmpty() || it == "." || it == ".." || '\\' in it }) return false
    val base = root.substringAfter(':').trimEnd('/')
    return base.isEmpty() || path == base || path.startsWith("$base/")
}
