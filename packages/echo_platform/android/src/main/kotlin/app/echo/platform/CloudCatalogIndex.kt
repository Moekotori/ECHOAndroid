package app.echo.platform

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import kotlin.coroutines.coroutineContext

internal class CloudCatalogIndex(context: Context) : SQLiteOpenHelper(context, "cloud-catalog.db", null, 1) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val scans = mutableMapOf<String, Scan>()
    private val errors = mutableMapOf<String, String>()

    private class Scan(val generation: String = UUID.randomUUID().toString(), var count: Int = 0, var job: Job? = null)
    internal class Page(val entries: List<Map<String, Any?>>, val folders: List<String>, val next: String?)

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE builds (source TEXT PRIMARY KEY, generation TEXT NOT NULL, count INT NOT NULL, finished INT NOT NULL)")
        db.execSQL("""CREATE TABLE tracks (source TEXT NOT NULL, generation TEXT NOT NULL, id TEXT NOT NULL,
            name TEXT NOT NULL, lookup TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(source,generation,id))""")
        db.execSQL("CREATE INDEX track_name ON tracks(source,generation,name,id)")
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) = Unit

    @Synchronized
    fun status(source: String): Map<String, Any?> {
        val scan = scans[source]
        val active = readableDatabase.rawQuery("SELECT count, finished FROM builds WHERE source=?", arrayOf(source))
            .use { if (it.moveToFirst()) it.getInt(0) to it.getLong(1) else 0 to 0L }
        return mapOf("running" to (scan != null), "scanned" to (scan?.count ?: 0),
            "count" to active.first, "indexedAt" to active.second, "error" to errors[source])
    }

    @Synchronized
    fun start(source: String, browse: suspend (String?, String?) -> Page) {
        if (scans.containsKey(source)) return
        errors.remove(source)
        val scan = Scan()
        scans[source] = scan
        scan.job = scope.launch {
            try {
                scan(source, scan, browse)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: CloudFailure) {
                synchronized(this@CloudCatalogIndex) { errors[source] = error.code }
            } catch (_: Exception) {
                synchronized(this@CloudCatalogIndex) { errors[source] = "cloudUnavailable" }
            }
        }.also { job ->
            job.invokeOnCompletion { synchronized(this) { if (scans[source] === scan) scans.remove(source) } }
        }
    }

    @Synchronized
    fun cancel(source: String) { scans[source]?.job?.cancel() }

    suspend fun remove(source: String) {
        synchronized(this) { scans[source]?.job }?.cancelAndJoin()
        synchronized(this) { errors.remove(source) }
        val db = writableDatabase
        db.delete("builds", "source=?", arrayOf(source))
        db.delete("tracks", "source=?", arrayOf(source))
    }

    fun search(source: String, query: String, offset: Int): Map<String, Any?> {
        require(query.length <= 256 && offset in 0..limit)
        val terms = browseTerms(query)
        val predicates = terms.joinToString("") { " AND instr(tracks.lookup, ?) > 0" }
        val rows = readableDatabase.rawQuery("""SELECT tracks.payload FROM builds JOIN tracks
            ON tracks.source=builds.source AND tracks.generation=builds.generation
            WHERE builds.source=? $predicates ORDER BY tracks.name, tracks.id LIMIT 61 OFFSET ?""",
            (listOf(source) + terms + offset.toString()).toTypedArray()).use { cursor -> buildList {
                while (cursor.moveToNext()) {
                    val row = JSONObject(cursor.getString(0))
                    add(row.keys().asSequence().associateWith { key -> row.get(key).takeUnless { it == JSONObject.NULL } })
                }
            } }
        return mapOf("entries" to rows.take(60), "next" to (offset + 60).toString().takeIf { rows.size > 60 })
    }

    private suspend fun scan(source: String, scan: Scan, browse: suspend (String?, String?) -> Page) {
        val db = writableDatabase
        val folders = ArrayDeque<String?>().apply { add(null) }
        val walked = HashSet<String>()
        val generation = scan.generation
        val previous = "source=? AND generation NOT IN (SELECT generation FROM builds WHERE source=?)"
        var count = 0
        var pages = 0
        try {
            db.delete("tracks", previous, arrayOf(source, source))
            while (folders.isNotEmpty()) {
                val folder = folders.removeFirst()
                val cursors = HashSet<String>()
                var cursor: String? = null
                do {
                    coroutineContext.ensureActive()
                    if (++pages > limit) throw CloudFailure("directoryTooLarge")
                    val page = browse(folder, cursor)
                    coroutineContext.ensureActive()
                    db.beginTransaction()
                    try {
                        for (row in page.entries) {
                            val key = row["key"] as? String ?: throw CloudFailure("serverError")
                            val fields = listOf("title", "name", "artist", "album").mapNotNull { row[it] as? String }
                            val values = ContentValues().apply {
                                put("source", source)
                                put("generation", generation)
                                put("id", key)
                                put("name", fields.firstOrNull().orEmpty().lowercase())
                                put("lookup", fields.joinToString("\n").lowercase())
                                put("payload", JSONObject(row).toString())
                            }
                            if (db.insertWithOnConflict("tracks", null, values, SQLiteDatabase.CONFLICT_IGNORE) >= 0) count++
                        }
                        if (count > limit) throw CloudFailure("directoryTooLarge")
                        db.setTransactionSuccessful()
                    } finally { db.endTransaction() }
                    synchronized(this) { scan.count = count }
                    for (child in page.folders) {
                        if (walked.add(child)) folders.add(child)
                    }
                    if (walked.size > limit) throw CloudFailure("directoryTooLarge")
                    cursor = page.next
                    if (cursor != null && !cursors.add(cursor)) throw CloudFailure("serverError")
                } while (cursor != null)
            }
            coroutineContext.ensureActive()
            val values = ContentValues().apply {
                put("source", source)
                put("generation", generation)
                put("count", count)
                put("finished", System.currentTimeMillis())
            }
            if (db.insertWithOnConflict("builds", null, values, SQLiteDatabase.CONFLICT_REPLACE) < 0) throw CloudFailure("saveFailed")
        } finally {
            db.delete("tracks", previous, arrayOf(source, source))
        }
    }

    private companion object { const val limit = 200_000 }
}
