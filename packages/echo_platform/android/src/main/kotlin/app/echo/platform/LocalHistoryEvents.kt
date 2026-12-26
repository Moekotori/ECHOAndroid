package app.echo.platform

import android.content.ContentResolver
import android.net.Uri
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.ListeningHistoryRepository
import app.echo.android.data.escapeSqlLikeArgument
import io.flutter.plugin.common.MethodCall
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** A page cursor identifies a listen, including multiple plays of the same song at the same time. */
internal class LocalHistoryEvents(
    private val database: EchoLibraryDatabase,
    private val history: ListeningHistoryRepository,
) {
    private data class Filter(val from: Long, val text: String)
    private data class Cursor(val time: Long, val id: Long)

    private fun filter(call: MethodCall): Filter {
        val days = when (call.argument<String>("range")) {
            "week" -> 7L
            "month" -> 30L
            "year" -> 365L
            "all", null -> null
            else -> throw IllegalArgumentException()
        }
        val start = days?.let {
            val zone = ZoneId.systemDefault()
            LocalDate.now(zone).minusDays(it - 1).atStartOfDay(zone).toInstant().toEpochMilli()
        }
        return Filter(start ?: 0, call.argument<String>("query").orEmpty().trim().take(256))
    }

    private fun page(filter: Filter, before: Cursor?, limit: Int): List<Map<String, Any?>> {
        val args = mutableListOf<Any>(filter.from)
        val sql = buildString {
            append("""SELECT id,trackId,title,artist,playedAtEpochMs,listenedMs,durationMs,source
                FROM library_play_events WHERE playedAtEpochMs >= ?""")
            if (before != null) {
                append(" AND (playedAtEpochMs < ? OR (playedAtEpochMs = ? AND id < ?))")
                args.addAll(listOf(before.time, before.time, before.id))
            }
            if (filter.text.isNotBlank()) {
                val pattern = "%" + escapeSqlLikeArgument(filter.text) + "%"
                append(""" AND (title LIKE ? ESCAPE '\' OR artist LIKE ? ESCAPE '\' OR album LIKE ? ESCAPE '\')""")
                args.addAll(listOf(pattern, pattern, pattern))
            }
            append(" ORDER BY playedAtEpochMs DESC,id DESC LIMIT ?")
            args.add(limit)
        }
        return database.query(SimpleSQLiteQuery(sql, args.toTypedArray())).use { c ->
            buildList {
                while (c.moveToNext()) add(mapOf(
                    "id" to c.getLong(0), "trackId" to c.getString(1), "title" to c.getString(2),
                    "artist" to c.getString(3), "playedAt" to c.getLong(4), "listenedMs" to c.getLong(5),
                    "durationMs" to c.getLong(6), "source" to c.getString(7),
                ))
            }
        }
    }

    suspend fun call(call: MethodCall): Any = withContext(Dispatchers.IO) {
        fun long(key: String) = requireNotNull(call.argument<Number>(key)).toLong()
        when (call.method) {
            "listeningEvents" -> page(filter(call), if (call.hasArgument("beforeId"))
                Cursor(long("beforeTime"), long("beforeId")) else null, 41)
            "deleteListeningEvent" -> {
                history.deleteEvent(long("id"))
                true
            }
            "clearListeningEvents" -> {
                history.clear()
                true
            }
            "pruneListeningEvents" -> database.withTransaction {
                // A hidden song is still in the library, and can be restored later.
                database.openHelper.writableDatabase.compileStatement("""
                    DELETE FROM library_play_events WHERE trackId NOT IN (SELECT trackId FROM library_hidden_tracks)
                      AND NOT EXISTS (SELECT 1 FROM library_tracks t WHERE t.id=library_play_events.trackId
                          AND TRIM(t.contentUri) != '')
                """).use { it.executeUpdateDelete() }
            }
            else -> throw IllegalArgumentException()
        }
    }

    suspend fun export(resolver: ContentResolver, uri: Uri, call: MethodCall): Int = withContext(Dispatchers.IO) {
        val filter = filter(call)
        val format = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss").withZone(ZoneId.systemDefault())
        val output = resolver.openOutputStream(uri, "wt")
            ?: throw LibraryFailure("documentUnavailable", "Cannot create history document")
        var cursor: Cursor? = null
        var written = 0
        output.bufferedWriter(Charsets.UTF_8).use { writer ->
            writer.appendLine("# ECHO · " + markdown(call.argument<String>("title").orEmpty().take(100)))
            writer.appendLine()
            while (true) {
                currentCoroutineContext().ensureActive()
                val rows = page(filter, cursor, 200)
                for (row in rows) {
                    val at = row.getValue("playedAt") as Long
                    val seconds = (row.getValue("listenedMs") as Long).coerceAtLeast(0) / 1000
                    val duration = "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
                    val text = listOf(row["title"], row["artist"]).filterIsInstance<String>()
                        .filter(String::isNotBlank).joinToString(" — ") { markdown(it) }
                    writer.appendLine("- ${format.format(Instant.ofEpochMilli(at))} · $text · $duration")
                    cursor = Cursor(at, row.getValue("id") as Long)
                    written++
                }
                if (rows.size < 200) break
            }
        }
        written
    }

    private fun markdown(value: String) = buildString {
        for (ch in value) {
            if (ch in "\\\u0060*_{}[]()<>!|#~&") append('\\')
            append(if (ch.isISOControl()) ' ' else ch)
        }
    }
}
