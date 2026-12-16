package app.echo.platform

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Keeps submissions across playback sessions and never automatically resends an ambiguous delivery. */
internal class NavidromeReports(context: Context, private val deliver: suspend (NavidromeMedia, Long) -> Unit) :
    SQLiteOpenHelper(context, "navidrome-reports.db", null, 1) {
    private val wake = Channel<Unit>(Channel.CONFLATED)
    private var running = false

    @Synchronized
    fun start() {
        if (running) return
        running = true
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            writableDatabase.execSQL("UPDATE reports SET state='unknown' WHERE state='sending'")
            for (ignored in wake) {
                try {
                    val wait = drain() ?: continue
                    withTimeoutOrNull(wait) { wake.receive() }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    delay(5_000)
                }
                wake.trySend(Unit)
            }
        }
        wake.trySend(Unit)
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE reports (
            id INTEGER PRIMARY KEY, source TEXT NOT NULL, song TEXT NOT NULL,
            title TEXT NOT NULL, timestamp INTEGER NOT NULL, state TEXT NOT NULL,
            retry_at INTEGER NOT NULL DEFAULT 0, attempts INTEGER NOT NULL DEFAULT 0,
            UNIQUE(source, song, timestamp))""")
        db.execSQL("CREATE INDEX report_delivery ON reports(state, retry_at)")
        db.execSQL("CREATE INDEX report_source ON reports(source, id)")
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) = Unit

    fun enqueue(media: NavidromeMedia, title: String, time: Long) {
        val values = ContentValues().apply {
            put("source", media.source)
            put("song", media.key)
            put("title", title.take(512))
            put("timestamp", time)
            put("state", "pending")
        }
        writableDatabase.insertWithOnConflict("reports", null, values, SQLiteDatabase.CONFLICT_IGNORE)
        wake.trySend(Unit)
    }

    fun page(source: String, offset: Int): Map<String, Any?> {
        require(offset in 0..1_000_000)
        val rows = readableDatabase.rawQuery(
            "SELECT id, title, timestamp, state FROM reports WHERE source=? ORDER BY id DESC LIMIT 61 OFFSET ?",
            arrayOf(source, offset.toString()),
        ).use { cursor -> buildList {
            while (cursor.moveToNext()) add(mapOf(
                "key" to cursor.getLong(0).toString(), "name" to cursor.getString(1),
                "position" to cursor.getLong(2), "state" to cursor.getString(3),
            ))
        } }
        return mapOf("entries" to rows.take(60), "position" to 0L, "index" to 0,
            "next" to (offset + 60).takeIf { rows.size > 60 })
    }

    fun resolve(source: String, id: Long, retry: Boolean) {
        val values = ContentValues().apply {
            put("state", if (retry) "pending" else "dismissed")
            put("retry_at", 0)
            put("attempts", 0)
        }
        if (writableDatabase.update("reports", values,
                "source=? AND id=? AND state IN ('pending','unknown','rejected')", arrayOf(source, id.toString())) == 0) {
            throw CloudFailure("navidromeReportChanged")
        }
        wake.trySend(Unit)
    }

    fun remove(source: String) {
        writableDatabase.delete("reports", "source=?", arrayOf(source))
    }

    private data class Pending(val id: Long, val media: NavidromeMedia, val time: Long, val retry: Long, val attempts: Int)

    private suspend fun drain(): Long? {
        val db = writableDatabase
        while (true) {
            val row = db.rawQuery("SELECT id, source, song, timestamp, retry_at, attempts FROM reports " +
                "WHERE state='pending' ORDER BY retry_at, id LIMIT 1", null).use { cursor ->
                if (!cursor.moveToFirst()) return null
                Pending(cursor.getLong(0), NavidromeMedia(cursor.getString(1), cursor.getString(2)),
                    cursor.getLong(3), cursor.getLong(4), cursor.getInt(5))
            }
            val wait = row.retry - System.currentTimeMillis()
            if (wait > 0) return wait
            val values = ContentValues().apply { put("state", "sending") }
            val args = arrayOf(row.id.toString())
            if (db.update("reports", values, "id=? AND state='pending'", args) == 0) continue
            val state = try {
                deliver(row.media, row.time)
                "sent"
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: NavidromeDeliveryFailure) {
                failure.state
            } catch (_: Exception) {
                "unknown"
            }
            values.put("state", state)
            if (state == "pending") {
                values.put("attempts", (row.attempts + 1).coerceAtMost(10))
                values.put("retry_at", System.currentTimeMillis() + (5_000L shl row.attempts.coerceIn(0, 7)))
            }
            db.update("reports", values, "id=? AND state='sending'", args)
            if (row.id % 64L == 0L) {
                db.execSQL("""DELETE FROM reports WHERE source=? AND state IN ('sent','dismissed') AND id < COALESCE(
                    (SELECT id FROM reports WHERE source=? AND state IN ('sent','dismissed')
                    ORDER BY id DESC LIMIT 1 OFFSET 1999), 0)""", arrayOf(row.media.source, row.media.source))
            }
        }
    }
}

internal class NavidromeDeliveryFailure(val state: String) : Exception()
