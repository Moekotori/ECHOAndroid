package app.echo.platform

import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * 设置里曲库总览的数字：曲目、专辑、艺人、总时长、占用空间和格式构成，一条 SQL 聚合完。
 *
 * 格式按扩展名分（与列表里的格式标签一致），没有文件名时看 MIME；无损里采样率高于 48 kHz 的算 Hi-Res。
 */
internal class LocalLibrarySummary(
    private val database: EchoLibraryDatabase,
    private val lastMediaScanMs: () -> Long,
) {
    suspend fun read(): Map<String, Any> = withContext(Dispatchers.IO) {
        database.query(SimpleSQLiteQuery(
            """SELECT COUNT(*), COUNT(DISTINCT NULLIF(albumKey, '')), COUNT(DISTINCT NULLIF(artistKey, '')),
                   COALESCE(SUM(durationMs), 0), COALESCE(SUM(sizeBytes), 0),
                   COALESCE(SUM(kind = 'dsd'), 0), COALESCE(SUM(kind = 'lossy'), 0),
                   COALESCE(SUM(kind = 'lossless' AND COALESCE(sampleRateHz, 0) > 48000), 0)
               FROM (SELECT t.albumKey, t.artistKey, t.durationMs, t.sizeBytes, t.sampleRateHz, $kind AS kind
                     FROM visible_library_tracks t WHERE t.source IN ('mediastore', 'saf'))""",
        )).use { row ->
            if (!row.moveToFirst()) return@use emptyMap()
            val tracks = row.getInt(0)
            val dsd = row.getInt(5)
            val lossy = row.getInt(6)
            val hiRes = row.getInt(7)
            mapOf(
                "tracks" to tracks,
                "lastMediaScanMs" to lastMediaScanMs(),
                "albums" to row.getInt(1),
                "artists" to row.getInt(2),
                "durationMs" to row.getLong(3),
                "bytes" to row.getLong(4),
                "dsd" to dsd,
                "lossy" to lossy,
                "hiRes" to hiRes,
                "lossless" to (tracks - dsd - lossy - hiRes).coerceAtLeast(0),
            )
        }
    }

    private companion object {
        const val file = "LOWER(COALESCE(t.fileName, ''))"
        const val mime = "LOWER(COALESCE(t.mimeType, ''))"
        const val kind = """CASE
            WHEN $file LIKE '%.dsf' OR $file LIKE '%.dff' OR $file LIKE '%.dsd'
              OR $mime IN ('audio/dsd', 'audio/x-dsd', 'audio/dsf', 'audio/x-dsf', 'audio/dff', 'audio/x-dff',
                'audio/x-dff-dst', 'audio/x-wavpack-dsd') THEN 'dsd'
            WHEN $file LIKE '%.mp3' OR $file LIKE '%.aac' OR $file LIKE '%.ogg' OR $file LIKE '%.opus' OR $file LIKE '%.m4a'
              OR ($file = '' AND $mime IN ('audio/mpeg', 'audio/aac', 'audio/mp4', 'audio/ogg', 'audio/opus')) THEN 'lossy'
            ELSE 'lossless' END"""
    }
}
