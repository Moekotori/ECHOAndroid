package app.echo.platform

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.lyrics.EchoLyricsSearchRequest
import app.echo.android.lyrics.ImportedLyricsStore
import app.echo.android.lyrics.OnlineLyricsCachePolicy
import app.echo.android.model.lyrics.EchoLyrics
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONException
import org.json.JSONObject

/** An offline index over explicit lyric selections and downloaded lyrics. */
internal class LocalLyricSearch(
    context: Context,
    private val library: EchoLibraryDatabase,
    private val describe: suspend (List<LibraryTrackEntity>) -> List<Map<String, Any?>>,
) {
    private val directory = File(context.filesDir, "lyrics")
    private val store = ImportedLyricsStore(context)
    private val lock = Mutex()
    private val index = object : SQLiteOpenHelper(context, "echo-lyric-search.db", null, 1) {
        override fun onConfigure(db: SQLiteDatabase) = db.setForeignKeyConstraintsEnabled(true)

        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("""CREATE TABLE documents (path TEXT PRIMARY KEY, size INTEGER NOT NULL,
                modified INTEGER NOT NULL, trackId TEXT, selected INTEGER NOT NULL, fingerprint TEXT)""")
            db.execSQL("CREATE INDEX document_tracks ON documents(trackId, selected)")
            db.execSQL("""CREATE TABLE lines (id INTEGER PRIMARY KEY, path TEXT NOT NULL REFERENCES documents(path) ON DELETE CASCADE,
                position INTEGER, text TEXT NOT NULL, normalized TEXT NOT NULL)""")
            db.execSQL("CREATE INDEX line_documents ON lines(path)")
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = error("Unknown lyric index version")
    }

    private data class FileVersion(val size: Long, val modified: Long)
    private data class Match(val id: String, val text: String, val position: Long?, val fingerprint: String?)

    suspend fun search(query: String, offset: Int, limit: Int): Map<String, Any?> = withContext(Dispatchers.IO) {
        lock.withLock {
            val term = normalized(query)
            if (term.isEmpty()) return@withLock mapOf("rows" to emptyList<Any>())
            val db = index.writableDatabase
            refresh(db)
            val results = mutableListOf<Pair<Match, LibraryTrackEntity>>()
            var skipped = 0
            db.rawQuery("""SELECT d.trackId, l.text, l.position, d.fingerprint FROM lines l JOIN documents d ON l.path = d.path
                WHERE l.id IN (SELECT MIN(l.id) FROM lines l JOIN documents d ON l.path = d.path
                  WHERE d.trackId IS NOT NULL AND instr(l.normalized, ?) > 0 AND (d.selected = 1 OR NOT EXISTS
                    (SELECT 1 FROM documents s WHERE s.trackId = d.trackId AND s.selected = 1)) GROUP BY d.trackId)
                ORDER BY d.trackId""", arrayOf(term)).use { cursor ->
                while (results.size <= limit) {
                    currentCoroutineContext().ensureActive()
                    val batch = buildList {
                        while (size < 100 && cursor.moveToNext()) {
                            add(Match(cursor.getString(0), cursor.getString(1),
                                if (cursor.isNull(2)) null else cursor.getLong(2), cursor.getString(3)))
                        }
                    }
                    if (batch.isEmpty()) break
                    val placeholders = List(batch.size) { "?" }.joinToString(",")
                    val tracks = library.trackDao().queryTracks(SimpleSQLiteQuery(
                        "SELECT * FROM visible_library_tracks WHERE source IN ('mediastore', 'saf') AND id IN ($placeholders)",
                        batch.map(Match::id).toTypedArray(),
                    )).associateBy(LibraryTrackEntity::id)
                    for (match in batch) {
                        val track = tracks[match.id] ?: continue
                        if (match.fingerprint != null && !OnlineLyricsCachePolicy.matches(
                                EchoLyrics(lines = emptyList(), metadata = mapOf("online_match_fingerprint" to match.fingerprint)),
                                EchoLyricsSearchRequest(track.title, track.artist, track.album, track.durationMs),
                            )) continue
                        if (skipped < offset) skipped++ else results += match to track
                        if (results.size > limit) break
                    }
                }
            }
            val page = results.take(limit)
            val described = describe(page.map { it.second })
            mapOf(
                "rows" to page.zip(described) { (match, track), wire ->
                    val position = match.position?.let { time ->
                        val upper = (track.durationMs - 1).takeIf { it >= 0 } ?: Long.MAX_VALUE
                        (time + store.lyricsOffsetForTrack(match.id)).coerceIn(0, upper)
                    }
                    mapOf("track" to wire, "line" to match.text, "positionMs" to position)
                },
                "next" to (offset + limit).takeIf { results.size > limit },
            )
        }
    }

    private suspend fun refresh(db: SQLiteDatabase) {
        val old = db.query("documents", arrayOf("path", "size", "modified"), null, null, null, null, null).use { cursor ->
            buildMap { while (cursor.moveToNext()) put(cursor.getString(0), FileVersion(cursor.getLong(1), cursor.getLong(2))) }
        }
        val files = listOf("selected", "downloads").flatMap { folder ->
            File(directory, folder).listFiles { file -> file.isFile && file.extension == "json" }.orEmpty().asList()
        }.associateBy { it.absolutePath }
        var legacy: Map<String, String>? = null
        db.beginTransaction()
        try {
            for (removed in old.keys - files.keys) db.delete("documents", "path = ?", arrayOf(removed))
            for ((path, file) in files) {
                currentCoroutineContext().ensureActive()
                val version = FileVersion(file.length(), file.lastModified())
                if (old[path] == version) continue
                val selected = file.parentFile?.name == "selected"
                val document = read(file, version.size)
                val metadata = document?.optJSONObject("metadata")
                val fingerprint = metadata?.takeUnless { it.optString("text_decoding_lossy") == "true" }
                    ?.optString("online_match_fingerprint")?.takeIf(String::isNotEmpty)
                val stamped = document?.optString("echoTrackId")?.takeIf(String::isNotBlank)
                if (document != null && stamped == null && legacy == null) legacy = legacyIds()
                val id = stamped ?: legacy?.get(file.nameWithoutExtension)
                db.delete("documents", "path = ?", arrayOf(path))
                db.insertOrThrow("documents", null, ContentValues().apply {
                    put("path", path); put("size", version.size); put("modified", version.modified)
                    put("selected", if (selected) 1 else 0); put("fingerprint", if (selected) null else fingerprint)
                    if ((selected || fingerprint != null) && document != null) put("trackId", id)
                })
                if (id != null) insertLines(db, path, document?.optJSONArray("lines"))
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private fun insertLines(db: SQLiteDatabase, path: String, lines: org.json.JSONArray?) {
        if (lines == null) return
        db.compileStatement("INSERT INTO lines(path, position, text, normalized) VALUES (?, ?, ?, ?)").use { statement ->
            for (i in 0 until minOf(lines.length(), 5_000)) {
                val line = lines.optJSONObject(i) ?: continue
                val time = line.optLong("start", -1L).takeIf { it in 0..604_800_000 }
                for (field in listOf("text", "translation")) {
                    val text = line.optString(field).trim().take(1_024)
                    if (text.isEmpty()) continue
                    statement.bindString(1, path)
                    if (time == null) statement.bindNull(2) else statement.bindLong(2, time)
                    statement.bindString(3, text)
                    statement.bindString(4, normalized(text))
                    statement.executeInsert()
                }
            }
        }
    }

    private fun read(file: File, size: Long): JSONObject? = try {
        if (size in 1L..2L * 1024 * 1024) JSONObject(file.readText()).takeIf { it.optInt("version") == 1 } else null
    } catch (_: IOException) {
        null
    } catch (_: JSONException) {
        null
    }

    private suspend fun legacyIds(): Map<String, String> = buildMap {
        val scope = currentCoroutineContext()
        val digest = MessageDigest.getInstance("SHA-256")
        library.query(SimpleSQLiteQuery("SELECT id FROM visible_library_tracks WHERE source IN ('mediastore', 'saf')")).use { cursor ->
            while (cursor.moveToNext()) {
                scope.ensureActive()
                val id = cursor.getString(0)
                val key = digest.digest(id.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
                put(key, id)
            }
        }
    }

    private fun normalized(text: String) = Normalizer.normalize(text, Normalizer.Form.NFKC)
        .lowercase(Locale.ROOT).replace(whitespace, " ").trim()

    private companion object { val whitespace = Regex("[\\s\\p{Z}]+") }
}
