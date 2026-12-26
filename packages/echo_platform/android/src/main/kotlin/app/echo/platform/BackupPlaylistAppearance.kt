package app.echo.platform

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import java.io.File
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

internal data class PlaylistAppearanceExport(val rows: JSONArray, val assets: Map<String, ByteArray>)

internal data class PlaylistStyle(val folder: String, val pinned: Boolean, val cover: ByteArray?)
internal data class PlaylistStyles(val rows: Map<Int, PlaylistStyle>, val skipped: Int) {
    val covers get() = rows.values.count { it.cover != null }
}

/** Index into document.playlists followed by mobileFilePlaylists. Local paths and unstable IDs
 * never go into the manifest. The restore transaction supplies the actual destination IDs. */
internal class BackupPlaylistAppearance(context: Context, private val db: EchoLibraryDatabase) {
    private val directory = File(context.filesDir, "playlist-covers")
    private fun entry(index: Int) = "assets/playlist-$index.jpg"
    private fun custom(uri: String?): File? = uri?.let(Uri::parse)?.takeIf { it.scheme == "file" }
        ?.path?.let(::File)?.takeIf {
            it.parentFile == directory && it.name.startsWith("cover-") && it.name.endsWith(".jpg") &&
                it.canonicalFile.parentFile == directory.canonicalFile && it.isFile
        }

    suspend fun export(ids: List<String>): PlaylistAppearanceExport {
        val local = mutableMapOf<String, Triple<String, Boolean, String?>>()
        db.query(SimpleSQLiteQuery("""SELECT p.id, COALESCE(m.folder,''), COALESCE(m.pinned,0), p.artworkUri
            FROM library_playlists p LEFT JOIN mobile_playlist_layout m ON m.playlistId=p.id
            WHERE m.folder!='' OR m.pinned=1 OR p.artworkUri IS NOT NULL""")).use { c ->
            while (c.moveToNext()) local[c.getString(0)] = Triple(c.getString(1), c.getInt(2) == 1, c.getString(3))
        }
        val rows = JSONArray()
        val assets = mutableMapOf<String, ByteArray>()
        var budget = PLAYLIST_COVERS_BYTES
        ids.forEachIndexed { index, id ->
            currentCoroutineContext().ensureActive()
            val (folder, pinned, uri) = local[id] ?: return@forEachIndexed
            val file = custom(uri)
            if (folder.isEmpty() && !pinned && file == null) return@forEachIndexed
            val row = JSONObject().put("index", index).put("folder", folder).put("pinned", pinned)
            if (file != null) {
                if (file.length() !in 1L..minOf(budget, PLAYLIST_COVER_BYTES).toLong() ||
                    assets.size >= 10_000 || index > 999_999) {
                    throw LibraryFailure("backupTooLarge", "Playlist artwork exceeds the archive limit")
                }
                val bytes = file.readBytes()
                assets[entry(index)] = bytes
                budget -= bytes.size
                row.put("cover", true)
            }
            rows.put(row)
        }
        return PlaylistAppearanceExport(rows, assets)
    }

    fun prepare(payload: JSONObject, assets: Map<String, ByteArray>, count: Int): PlaylistStyles {
        val manifest = payload.optJSONArray("mobilePlaylistAppearance") ?: return PlaylistStyles(emptyMap(), 0)
        require(manifest.length() <= count)
        val result = mutableMapOf<Int, PlaylistStyle>()
        var skipped = 0
        for (i in 0 until manifest.length()) {
            val row = manifest.getJSONObject(i)
            val index = row.getInt("index")
            require(index in 0 until count && index !in result)
            val folder = row.optString("folder")
            require(folder.isEmpty() || folder.split('/').let { parts -> parts.size <= 6 && parts.all {
                it.isNotBlank() && it.length <= 60 && it != "." && it != ".." && it.none(Char::isISOControl)
            } })
            val requested = row.optBoolean("cover")
            val bytes = if (requested) assets[entry(index)]?.takeIf(::validCover) else null
            if (requested && bytes == null) skipped++
            result[index] = PlaylistStyle(folder, row.optBoolean("pinned"), bytes)
        }
        return PlaylistStyles(result, skipped)
    }

    private fun validCover(bytes: ByteArray): Boolean {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outMimeType != "image/jpeg" || bounds.outWidth !in 1..2560 || bounds.outHeight !in 1..2560) return false
        val sample = BitmapFactory.Options().apply { inSampleSize = 4 }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, sample) ?: return false
        decoded.recycle()
        return true
    }

    /** Run inside the same transaction as playlist restoration. Preserve any local customizations. */
    suspend fun apply(styles: PlaylistStyles, destinations: Map<Int, String>, created: MutableList<File>): Int {
        val sql = db.openHelper.writableDatabase
        var skipped = styles.skipped
        for ((index, style) in styles.rows) {
            currentCoroutineContext().ensureActive()
            val id = destinations[index]
            if (id == null) {
                if (style.cover != null) skipped++
                continue
            }
            if (style.folder.isNotEmpty() || style.pinned) {
                sql.execSQL("INSERT OR IGNORE INTO mobile_playlist_layout(playlistId,folder,pinned) VALUES(?,?,?)",
                    arrayOf<Any>(id, style.folder, if (style.pinned && !id.startsWith("local:rule:")) 1 else 0))
            }
            val bytes = style.cover ?: continue
            val playlist = db.playlistDao().getPlaylist(id) ?: continue
            if (custom(playlist.artworkUri) != null || id.startsWith("local:rule:")) continue
            check(directory.isDirectory || directory.mkdirs())
            val file = File.createTempFile("cover-", ".jpg", directory)
            created.add(file)
            file.writeBytes(bytes)
            db.playlistDao().setArtwork(id, Uri.fromFile(file).toString(),
                maxOf(System.currentTimeMillis(), playlist.updatedAtEpochMs + 1))
        }
        return skipped
    }
}
