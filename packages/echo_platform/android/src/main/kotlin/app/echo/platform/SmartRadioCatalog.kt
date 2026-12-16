package app.echo.platform

import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.EchoLibraryDatabase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** Bounded catalog pools and listening signals for the Android playback session. */
internal class SmartRadioCatalog(private val database: EchoLibraryDatabase) {
    suspend fun pick(
        seed: RadioIdentity,
        albumOnly: Boolean,
        excluded: Set<String>,
        history: List<RadioIdentity>,
        count: Int,
        rules: SmartRadioRules,
    ): List<RadioPick> = withContext(Dispatchers.IO) {
        val keys = rows("SELECT artistKey, albumKey, genreKey, composerKey FROM library_tracks WHERE id=?", seed.id) {
            (0..3).map { index -> getString(index).orEmpty() }
        }.firstOrNull() ?: return@withContext emptyList()
        val (artist, album, genre, composer) = keys
        val ids = linkedSetOf<String>()
        val relations = mutableMapOf<String, String>()
        fun pool(filter: String, vararg args: String, order: String = "") {
            ensureActive()
            ids += rows("SELECT id FROM visible_library_tracks WHERE $local AND ($filter) $order LIMIT 128", *args) { getString(0) }
        }
        if (albumOnly) {
            if (album.isBlank()) return@withContext emptyList()
            pool("albumKey=?", album, order = "ORDER BY discNumber, trackNumber, id")
        } else {
            when (rules.strategy) {
                SmartRadioStrategy.similar -> {
                    for (kind in listOf("Work", "Composer", "Conductor", "Performer", "Producer")) {
                        ensureActive()
                        val matches = rows(
                            """SELECT DISTINCT sibling.trackId FROM library_music_relations seed
                                JOIN library_music_relations sibling ON sibling.kind=seed.kind AND sibling.entityKey=seed.entityKey
                                WHERE seed.trackId=? AND seed.kind=? LIMIT 128""", seed.id, kind,
                        ) { getString(0) }
                        ids += matches
                        matches.forEach { relations.putIfAbsent(it, kind.lowercase()) }
                    }
                    if (composer.isNotBlank()) {
                        val matches = rows("SELECT id FROM visible_library_tracks WHERE $local AND composerKey=? LIMIT 128", composer) { getString(0) }
                        ids += matches
                        matches.forEach { relations.putIfAbsent(it, "composer") }
                    }
                    if (artist.isNotBlank()) pool("artistKey=?", artist)
                    if (album.isNotBlank()) pool("albumKey=?", album)
                    if (genre.isNotBlank()) pool("genreKey=?", genre)
                }
                SmartRadioStrategy.deepCuts -> pool("id IN (SELECT trackId FROM library_favorites LIMIT 128)")
                SmartRadioStrategy.recentlyAdded -> pool("1", order = "ORDER BY dateModifiedSeconds DESC, title, id")
                SmartRadioStrategy.night -> pool("""id IN (SELECT DISTINCT trackId FROM
                    (SELECT trackId, localHour FROM library_play_events ORDER BY playedAtEpochMs DESC LIMIT 512)
                    WHERE localHour IN (23,0,1,2,3,4) LIMIT 128)""")
                SmartRadioStrategy.headphoneTest -> {
                    pool("sampleRateHz>=88200", order = "ORDER BY sampleRateHz DESC, id")
                    pool("id IN (SELECT trackId FROM library_duplicate_members WHERE generation=$qualityGeneration AND bitDepth>=24 LIMIT 128)")
                }
            }
            pool("""id IN (SELECT id FROM library_tracks WHERE rowid IN
                (WITH RECURSIVE bounds(mx) AS (SELECT max(rowid) FROM library_tracks),
                probes(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM probes WHERE n<384)
                SELECT (SELECT rowid FROM library_tracks WHERE rowid>=1+(random() & 2147483647)%nullif(mx,0)
                    ORDER BY rowid LIMIT 1) FROM probes CROSS JOIN bounds))""")
            if (ids.size < 128) pool("1", order = "ORDER BY id")
        }
        val order = ids.withIndex().associate { (index, id) -> id to index }
        val candidates = ids.asSequence().filterNot { it == seed.id || it in excluded }.chunked(200).flatMap { batch ->
            ensureActive()
            signals(batch, relations).asSequence()
        }.map { signal ->
            signal.rank(rules.strategy, seed, genre, order.getValue(signal.identity.id))
        }.toList()
        rules.choose(candidates, history, count)
    }

    private fun signals(ids: List<String>, relations: Map<String, String>): List<RadioSignals> = rows(
        """SELECT t.id, t.artist, t.album, t.albumArtist, t.genreKey, f.trackId IS NOT NULL,
          coalesce(s.playCount, 0),
          (SELECT count(*) FROM (SELECT 1 FROM library_play_events e WHERE e.trackId=t.id LIMIT 100)),
          (SELECT coalesce(sum(durationMs>0 AND listenedMs>=durationMs*0.9),0) FROM
            (SELECT durationMs, listenedMs FROM library_play_events e WHERE e.trackId=t.id ORDER BY id DESC LIMIT 100)),
          (SELECT coalesce(sum(localHour IN (23,0,1,2,3,4)),0) FROM
            (SELECT localHour FROM library_play_events e WHERE e.trackId=t.id ORDER BY id DESC LIMIT 100)),
          max(0, (strftime('%s','now') - s.lastPlayedAtEpochMs / 1000.0) / 86400),
          max(0, (strftime('%s','now') - nullif(t.dateModifiedSeconds,0)) / 86400.0),
          coalesce(q.sampleRateHz,t.sampleRateHz,0), coalesce(q.codecMime,t.mimeType), t.fileName,
          coalesce(q.bitrate,t.sizeBytes*8000.0 / nullif(t.durationMs,0),0), coalesce(q.bitDepth,0)
          FROM visible_library_tracks t LEFT JOIN library_favorites f ON f.trackId=t.id
          LEFT JOIN library_playback_stats s ON s.trackId=t.id
          LEFT JOIN library_duplicate_members q ON q.trackId=t.id AND q.generation=$qualityGeneration
          WHERE t.$local AND t.id IN (${ids.joinToString { "?" }})""", *ids.toTypedArray(),
    ) {
        val mime = getString(13).orEmpty().lowercase().substringAfter('/')
        val extension = getString(14).orEmpty().substringAfterLast('.').lowercase()
        val lossless = mime.removePrefix("x-") in losslessTypes || extension in losslessTypes
        RadioSignals(
            RadioIdentity.from(getString(0), getString(1), getString(2), getString(3)),
            getString(4), relations[getString(0)], getInt(5) != 0, getInt(6), getInt(7), getInt(8), getInt(9),
            if (isNull(10)) null else getDouble(10), if (isNull(11)) null else getDouble(11),
            getInt(12), getInt(16), lossless, getDouble(15),
        )
    }

    private fun <T> rows(sql: String, vararg args: String, read: android.database.Cursor.() -> T): List<T> =
        database.query(SimpleSQLiteQuery(sql.trimIndent(), args)).use { cursor ->
            buildList { while (cursor.moveToNext()) add(cursor.read()) }
        }

    private companion object {
        const val local = "source IN ('mediastore', 'saf')"
        const val qualityGeneration = "(SELECT generation FROM library_duplicate_control WHERE id=0)"
        val losslessTypes = setOf("alac", "ape", "dsd", "dsf", "dff", "flac", "pcm", "wav", "wave", "aiff")
    }
}
