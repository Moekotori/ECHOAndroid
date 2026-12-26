package app.echo.platform

import android.database.Cursor
import androidx.room.withTransaction
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * 听歌记录页的统计：总览、柱状图、24 小时分布、几项小结和排行榜。
 *
 * 时段以今天为最后一天往前滚动（7 / 30 / 365 天），与旧版 ListeningHistoryPolicy 一致；
 * 名次变化与总时长对比都拿紧挨着的上一个同长时段来比。聚合都在 SQL 里做，
 * 只有「最长连续听歌」需要按时间顺序扫一遍起止时间两列。
 */
internal class LocalListeningReport(
    private val database: EchoLibraryDatabase,
    private val zone: () -> ZoneId = ZoneId::systemDefault,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private data class Window(val from: Long, val until: Long, val previousFrom: Long?, val days: Long?)

    private fun window(range: String): Window {
        val days = when (range) {
            "week" -> 7L
            "month" -> 30L
            "year" -> 365L
            "all" -> null
            else -> throw IllegalArgumentException("Unknown listening range")
        }
        val until = now() + 1
        if (days == null) return Window(0L, until, null, null)
        val today = Instant.ofEpochMilli(now()).atZone(zone()).toLocalDate()
        val from = today.minusDays(days - 1).atStartOfDay(zone()).toInstant().toEpochMilli()
        val previousFrom = today.minusDays(days * 2 - 1).atStartOfDay(zone()).toInstant().toEpochMilli()
        return Window(from, until, previousFrom, days)
    }

    suspend fun monthlyRecap(monthsAgo: Int): Map<String, Any?> = withContext(Dispatchers.IO) {
        require(monthsAgo in 0..12)
        val timeZone = zone()
        val today = Instant.ofEpochMilli(now()).atZone(timeZone)
        val month = YearMonth.from(today).minusMonths(monthsAgo.toLong())
        val start = month.atDay(1).atStartOfDay(timeZone).toInstant().toEpochMilli()
        val finish = month.plusMonths(1).atDay(1).atStartOfDay(timeZone).toInstant().toEpochMilli()
        val args = arrayOf<Any>(start, minOf(finish, now() + 1))
        database.withTransaction {
            val totals = one(
                """
                SELECT COUNT(*), COALESCE(SUM(listenedMs), 0), COUNT(DISTINCT trackId),
                       COUNT(DISTINCT NULLIF(LOWER(TRIM(artist)), ''))
                FROM library_play_events WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ?
                """, args,
            ) { row -> List(4) { row.getLong(it) } }!!
            val top = one(
                """
                SELECT MAX(title), MAX(artist) FROM library_play_events
                WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ?
                GROUP BY trackId ORDER BY SUM(listenedMs) DESC, COUNT(*) DESC, trackId LIMIT 1
                """, args,
            ) { row -> row.getString(0) to row.getString(1) }
            mapOf(
                "start" to start, "plays" to totals[0], "listenedMs" to totals[1],
                "tracks" to totals[2], "artists" to totals[3],
                "topTitle" to top?.first, "topArtist" to top?.second,
            )
        }
    }

    suspend fun report(range: String): Map<String, Any?> = withContext(Dispatchers.IO) {
        val w = window(range)
        database.withTransaction {
            val args = arrayOf<Any>(w.from, w.until)
            val totals = one("""
                SELECT COUNT(*), COALESCE(SUM(listenedMs), 0), COUNT(DISTINCT trackId),
                       COUNT(DISTINCT LOWER(TRIM(artist))), COUNT(DISTINCT localEpochDay),
                       SUM(CASE WHEN durationMs > 0 AND listenedMs >= durationMs * 0.8 THEN 1 ELSE 0 END),
                       SUM(CASE WHEN durationMs > 0 THEN 1 ELSE 0 END)
                FROM library_play_events WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ?
            """, args) { c -> List(7) { c.getLong(it) } }!!
            val previous = w.previousFrom?.let { prev ->
                one("SELECT COALESCE(SUM(listenedMs), 0) FROM library_play_events WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ?",
                    arrayOf(prev, w.from)) { it.getLong(0) }
            }
            val hours = IntArray(24)
            each("SELECT localHour, COUNT(*) FROM library_play_events WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ? GROUP BY localHour", args) {
                val h = it.getInt(0)
                if (h in 0..23) hours[h] = it.getInt(1)
            }
            val newTracks = one("""
                SELECT COUNT(*) FROM (SELECT MIN(playedAtEpochMs) AS first FROM library_play_events GROUP BY trackId)
                WHERE first >= ? AND first < ?
            """, args) { it.getInt(0) }
            val mostSkipped = one("""
                SELECT MAX(title) FROM library_play_events
                WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ? AND durationMs > 0 AND listenedMs < durationMs * 0.3
                GROUP BY trackId HAVING COUNT(*) >= 2 ORDER BY COUNT(*) DESC LIMIT 1
            """, args) { it.getString(0) }
            val (sessionMs, sessionStart) = longestSession(w)
            mapOf(
                "plays" to totals[0].toInt(),
                "listenedMs" to totals[1],
                "tracks" to totals[2].toInt(),
                "artists" to totals[3].toInt(),
                "activeDays" to totals[4].toInt(),
                "completed" to totals[5].toInt(),
                "completable" to totals[6].toInt(),
                "previousListenedMs" to previous,
                "buckets" to buckets(w),
                "playsByHour" to hours.toList(),
                "longestSessionMs" to sessionMs,
                "longestSessionStart" to sessionStart,
                "newTracks" to (newTracks ?: 0),
                "mostSkipped" to mostSkipped,
                "recent" to recent(),
            )
        }
    }

    /** 近 7 / 30 天按天，近一年按月，全部按年；没有记录的格子补零，让柱子位置固定。 */
    private fun buckets(w: Window): List<Map<String, Any>> {
        val today = Instant.ofEpochMilli(now()).atZone(zone()).toLocalDate()
        fun ms(date: LocalDate) = date.atStartOfDay(zone()).toInstant().toEpochMilli()
        return when {
            w.days == 7L || w.days == 30L -> {
                val first = today.minusDays(w.days - 1)
                val byDay = HashMap<Long, Long>()
                each("""SELECT localEpochDay, SUM(listenedMs) FROM library_play_events
                        WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ? GROUP BY localEpochDay""",
                    arrayOf(w.from, w.until)) { byDay[it.getLong(0)] = it.getLong(1) }
                (0 until w.days).map { i ->
                    val day = first.plusDays(i)
                    mapOf("start" to ms(day), "listenedMs" to (byDay[day.toEpochDay()] ?: 0L))
                }
            }
            w.days == 365L -> {
                val byMonth = HashMap<String, Long>()
                each("""SELECT substr(date(localEpochDay * 86400, 'unixepoch'), 1, 7), SUM(listenedMs)
                        FROM library_play_events WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ? GROUP BY 1""",
                    arrayOf(w.from, w.until)) { byMonth[it.getString(0)] = it.getLong(1) }
                val current = YearMonth.from(today)
                (11 downTo 0).map { back ->
                    val m = current.minusMonths(back.toLong())
                    mapOf("start" to ms(m.atDay(1)), "listenedMs" to (byMonth[m.toString()] ?: 0L))
                }
            }
            else -> {
                val byYear = sortedMapOf<Int, Long>()
                each("""SELECT CAST(substr(date(localEpochDay * 86400, 'unixepoch'), 1, 4) AS INTEGER), SUM(listenedMs)
                        FROM library_play_events GROUP BY 1""", emptyArray()) { byYear[it.getInt(0)] = it.getLong(1) }
                if (byYear.isEmpty()) return emptyList()
                (byYear.firstKey()..today.year).map { y ->
                    mapOf("start" to ms(LocalDate.of(y, 1, 1)), "listenedMs" to (byYear[y] ?: 0L))
                }
            }
        }
    }

    /** 相邻两次播放间隔不超过 10 分钟就算同一段连续收听。 */
    private fun longestSession(w: Window): Pair<Long, Long?> {
        var best = 0L
        var bestStart: Long? = null
        var start = -1L
        var end = -1L
        var listened = 0L
        each("""SELECT playedAtEpochMs, MAX(listenedMs, 0) FROM library_play_events
                WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ? ORDER BY playedAtEpochMs""",
            arrayOf(w.from, w.until)) {
            val at = it.getLong(0)
            val ms = it.getLong(1)
            if (start < 0 || at > end + SESSION_GAP_MS) {
                start = at
                listened = 0L
            }
            listened += ms
            end = maxOf(end, at + ms)
            if (listened > best) {
                best = listened
                bestStart = start
            }
        }
        return best to bestStart
    }

    private fun recent(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        each("""SELECT id, trackId, title, artist, playedAtEpochMs, listenedMs, durationMs, source
                FROM library_play_events ORDER BY playedAtEpochMs DESC, id DESC LIMIT $RECENT_LIMIT""", emptyArray()) {
            out += mapOf(
                "id" to it.getLong(0), "trackId" to it.getString(1), "title" to it.getString(2),
                "artist" to it.getString(3), "playedAt" to it.getLong(4), "listenedMs" to it.getLong(5),
                "durationMs" to it.getLong(6), "source" to it.getString(7),
            )
        }
        return out
    }

    suspend fun ranking(range: String, kind: String, order: String, limit: Int): Map<String, Any?> =
        withContext(Dispatchers.IO) {
            val w = window(range)
            val size = limit.coerceIn(1, 100)
            database.withTransaction {
                val current = rank(kind, order, w.from, w.until, size)
                val previous = w.previousFrom?.let { prev ->
                    rank(kind, order, prev, w.from, PREVIOUS_LIMIT).mapIndexed { i, row -> row["key"] to i + 1 }.toMap()
                }
                mapOf(
                    "compared" to (previous != null),
                    "entries" to current.map { row -> row + ("previousRank" to previous?.get(row["key"])) },
                )
            }
        }

    private fun rank(kind: String, order: String, from: Long, until: Long, limit: Int): List<Map<String, Any?>> {
        val (key, title, subtitle, filter) = when (kind) {
            "tracks" -> listOf("trackId", "MAX(title)", "MAX(artist)", "")
            "albums" -> listOf("LOWER(TRIM(album))", "MAX(album)", "MAX(artist)", "AND album IS NOT NULL AND TRIM(album) != ''")
            "artists" -> listOf("LOWER(TRIM(artist))", "MAX(artist)", "NULL", "AND TRIM(artist) != ''")
            else -> throw IllegalArgumentException("Unknown ranking kind")
        }
        val sort = when (order) {
            "plays" -> "plays DESC, listened DESC"
            "time" -> "listened DESC, plays DESC"
            else -> throw IllegalArgumentException("Unknown ranking order")
        }
        val out = ArrayList<Map<String, Any?>>()
        each("""
            SELECT $key AS k, $title, $subtitle, MAX(trackId), COUNT(*) AS plays,
                   COALESCE(SUM(listenedMs), 0) AS listened, COUNT(DISTINCT trackId)
            FROM library_play_events
            WHERE playedAtEpochMs >= ? AND playedAtEpochMs < ? $filter
            GROUP BY k ORDER BY $sort LIMIT $limit
        """, arrayOf(from, until)) {
            out += mapOf(
                "key" to it.getString(0), "title" to it.getString(1), "subtitle" to it.getString(2),
                "coverTrackId" to it.getString(3), "plays" to it.getInt(4), "listenedMs" to it.getLong(5),
                "tracks" to it.getInt(6),
            )
        }
        return out
    }

    private inline fun <T> one(sql: String, args: Array<Any>, read: (Cursor) -> T): T? =
        database.query(SimpleSQLiteQuery(sql.trimIndent(), args)).use { c -> if (c.moveToFirst()) read(c) else null }

    private inline fun each(sql: String, args: Array<Any>, read: (Cursor) -> Unit) {
        database.query(SimpleSQLiteQuery(sql.trimIndent(), args)).use { c -> while (c.moveToNext()) read(c) }
    }

    private companion object {
        const val SESSION_GAP_MS = 10 * 60 * 1000L
        const val RECENT_LIMIT = 40
        const val PREVIOUS_LIMIT = 200
    }
}
