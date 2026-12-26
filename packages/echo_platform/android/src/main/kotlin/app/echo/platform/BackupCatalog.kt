package app.echo.platform

import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.data.ArchivedSelection
import app.echo.android.data.pinSmartPlaylistToHome
import app.echo.android.data.saveSmartPlaylist
import app.echo.android.data.BackupPlaylistPlan
import app.echo.android.data.planBackupPlaylists
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibrarySmartRuleEntity
import app.echo.android.data.hiddenTrackIds
import app.echo.android.data.hideTracks
import app.echo.android.data.resolveBackupTrack
import app.echo.android.data.restoreBackupBookmarks
import app.echo.android.model.backup.EchoBackupDocument
import app.echo.android.model.backup.EchoBackupTrackRef
import app.echo.android.model.library.EchoSmartPlaylistRule
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

private const val MAX_CHOICES = 100_000

/** Zero overrides the embedded rating without writing the file. Null keeps the file rating. */
internal data class TrackChoice(val track: EchoBackupTrackRef, val hidden: Boolean, val rating: Int?)

internal fun decodeTrackChoices(payload: JSONObject): List<TrackChoice> {
    val rows = payload.optJSONArray("mobileTrackChoices") ?: return emptyList()
    require(rows.length() <= MAX_CHOICES)
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        val rating = if (row.isNull("rating")) null else row.getInt("rating").also { require(it in 0..5) }
        val hidden = row.optBoolean("hidden")
        require(hidden || rating != null)
        val ref = EchoBackupTrackRef(row.getString("title"), row.getString("artist"),
            row.optString("relativePath").ifBlank { null }, row.getLong("durationMs"), row.optString("album").ifBlank { null })
        TrackChoice(ref, hidden, rating)
    }
}

internal data class CatalogPlan(
    val matches: Map<EchoBackupTrackRef, String?>,
    val related: Map<EchoBackupTrackRef, String?>,
    val smartTargets: Map<Int, LibrarySmartRuleEntity>,
    val hidden: Set<String>,
    val ratings: Map<String, Int>,
    val ratingConflicts: Map<String, Int>,
    val ruleConflicts: Map<Int, LibrarySmartRuleEntity>,
    val pointConflicts: Map<Int, String>,
    val invalidPoints: Set<Int>,
    val skippedChoices: Int,
    val playlists: List<BackupPlaylistPlan>,
) {
    val missing get() = matches.values.count { it == null } + invalidPoints.size
    val skipped get() = ratingConflicts.size + pointConflicts.size + ruleConflicts.size + skippedChoices
}

internal data class CatalogResult(val playlists: Int, val favorites: Int, val skipped: Int)

internal class BackupCatalog(private val db: EchoLibraryDatabase, private val repository: EchoLibraryRepository) {
    fun exportChoices(archived: List<ArchivedSelection>): JSONArray {
        val rows = JSONArray()
        db.query(SimpleSQLiteQuery(
            """SELECT t.title, t.artist, t.album, t.relativePath, t.durationMs, t.localRating, h.trackId
                FROM library_tracks t LEFT JOIN library_hidden_tracks h ON t.id = h.trackId
                WHERE t.source IN ('mediastore', 'saf') AND (t.localRating IS NOT NULL OR h.trackId IS NOT NULL)
                ORDER BY t.id LIMIT ${MAX_CHOICES + 1}""",
        )).use { c ->
            while (c.moveToNext()) {
                require(rows.length() < MAX_CHOICES)
                rows.put(JSONObject().apply {
                    put("title", c.getString(0))
                    put("artist", c.getString(1))
                    putOpt("album", c.getString(2))
                    putOpt("relativePath", c.getString(3))
                    put("durationMs", c.getLong(4))
                    if (!c.isNull(5)) put("rating", c.getInt(5))
                    if (!c.isNull(6)) put("hidden", true)
                })
            }
        }
        for ((track) in archived) {
            val rating = track.localRating ?: continue
            require(rows.length() < MAX_CHOICES)
            rows.put(JSONObject().put("title", track.title).put("artist", track.artist)
                .putOpt("album", track.album).putOpt("relativePath", track.relativePath)
                .put("durationMs", track.durationMs).put("rating", rating))
        }
        return rows
    }

    suspend fun preview(document: EchoBackupDocument, choices: List<TrackChoice>,
        related: Set<EchoBackupTrackRef> = emptySet()): CatalogPlan {
        val refs = buildSet {
            document.playlists.forEach { if (it.smartRule == null) addAll(it.tracks) }
            addAll(document.favorites)
            document.bookmarks.forEach { add(it.track) }
            choices.forEach { add(it.track) }
        }
        val resolved = (refs + related).associateWith { ref ->
            currentCoroutineContext().ensureActive()
            repository.resolveBackupTrack(ref)
        }
        // Allow a moved file to match by tags, but never let two distinct original
        // folders claim the same recording. A repeat of the same reference is valid.
        val safe = resolved.toMutableMap()
        for ((id, group) in resolved.keys.groupBy { resolved[it] }) {
            if (id == null || group.mapNotNull { it.relativePath }.distinct().size < 2) continue
            val folder = db.trackDao().getTrackById(id)?.relativePath
            for (ref in group) if (folder == null || ref.relativePath != folder) safe[ref] = null
        }
        val matches = refs.associateWith { safe[it] }
        val existing = db.playlistDao().getPlaylistsBySource("mediastore")
            .filter { it.id.startsWith(EchoSmartPlaylistRule.IdPrefix) }
        val targets = mutableMapOf<Int, LibrarySmartRuleEntity>()
        val rules = mutableMapOf<Int, LibrarySmartRuleEntity>()
        val available = existing.mapNotNull { row ->
            db.experienceDao().rule(row.id)?.let { row.name.lowercase() to it }
        }.groupBy({ it.first }, { it.second }).mapValues { it.value.toMutableList() }
        // Reserve every exact rule before allocating same-name conflicts.
        for (exact in listOf(true, false)) document.playlists.forEachIndexed { index, list ->
            val rule = list.smartRule ?: return@forEachIndexed
            if (index in targets) return@forEachIndexed
            val options = available[list.name.lowercase()] ?: return@forEachIndexed
            val match = options.firstOrNull { !exact || it.toRule() == rule } ?: return@forEachIndexed
            options.remove(match)
            targets[index] = match
            if (!exact) rules[index] = match
        }
        val pointConflicts = mutableMapOf<Int, String>()
        val invalid = mutableSetOf<Int>()
        val positions = mutableSetOf<Pair<String, Long>>()
        document.bookmarks.forEachIndexed { index, point ->
            val id = matches[point.track] ?: return@forEachIndexed
            val duration = db.trackDao().getTrackById(id)?.durationMs ?: 0
            if ((duration > 0 && point.positionMs >= duration) || !positions.add(id to point.positionMs)) {
                invalid += index
                return@forEachIndexed
            }
            val label = db.experienceDao().bookmarkAt(id, point.positionMs)?.label ?: return@forEachIndexed
            if (label != point.label.trim()) pointConflicts[index] = label
        }
        val hidden = mutableSetOf<String>()
        val ratings = mutableMapOf<String, Int>()
        val conflicts = mutableMapOf<String, Int>()
        var skippedChoices = 0
        val grouped = choices.groupBy { matches[it.track] }
        val alreadyHidden = repository.hiddenTrackIds(grouped.keys.filterNotNull())
        for ((id, rows) in grouped) {
            if (id == null) continue
            if (rows.distinct().size > 1) {
                skippedChoices += rows.size
                continue
            }
            val choice = rows.first()
            if (choice.hidden && id !in alreadyHidden) hidden += id
            val rating = choice.rating ?: continue
            val local = db.trackDao().getTrackById(id)?.localRating
            if (local == null) ratings[id] = rating else if (local != rating) conflicts[id] = local
        }
        return CatalogPlan(matches, related.associateWith { safe[it] }, targets, hidden, ratings, conflicts, rules, pointConflicts, invalid, skippedChoices,
            repository.planBackupPlaylists(document.playlists, matches))
    }

    /** Called inside the restore transaction. The preview determines every writable track. */
    suspend fun apply(document: EchoBackupDocument, choices: List<TrackChoice>, plan: CatalogPlan,
        ruleAction: String, replaceLabels: Boolean, destinations: MutableMap<Int, String> = mutableMapOf()): CatalogResult {
        val current = preview(document, choices, plan.related.keys)
        if (plan != current.copy(related = plan.related) ||
            document.history.any { plan.related[it.track] != current.related[it.track] }) {
            throw LibraryFailure("backupChanged", "Library changed since preview")
        }
        require(ruleAction in setOf("keep", "copy", "replace"))
        val usedNames = (db.playlistDao().getPlaylistsBySource("mediastore").map { it.name } +
            document.playlists.map { it.name }).mapTo(hashSetOf()) { it.lowercase() }
        fun copyName(name: String): String {
            var number = 2
            while (true) {
                val suffix = " ($number)"
                val candidate = name.take(100 - suffix.length).trimEnd() + suffix
                if (usedNames.add(candidate.lowercase())) return candidate
                number++
            }
        }
        val ordinary = document.playlists.indices.filter { document.playlists[it].smartRule == null }
        val catalog = repository.restoreBackupCatalog(ordinary.map { document.playlists[it] },
            document.favorites, plan.matches, onRestore = { i, id -> destinations[ordinary[i]] = id })
        var smartCount = 0
        document.playlists.forEachIndexed { index, list ->
            val rule = list.smartRule ?: return@forEachIndexed
            val conflict = index in plan.ruleConflicts
            if (conflict && ruleAction == "keep") return@forEachIndexed
            val copy = conflict && ruleAction == "copy"
            val id = if (copy) null else plan.smartTargets[index]?.playlistId
            val restored = repository.saveSmartPlaylist(id, if (copy) copyName(list.name) else list.name, rule)
            destinations[index] = restored.id
            if (list.pinnedToHome) repository.pinSmartPlaylistToHome(restored.id, true)
            smartCount++
        }
        val bookmarks = document.bookmarks.filterIndexed { index, item ->
            index !in plan.invalidPoints && plan.matches[item.track] != null &&
                (replaceLabels || index !in plan.pointConflicts)
        }
        val failed = repository.restoreBackupBookmarks(bookmarks, plan.matches, replaceLabels)
        for ((id, rating) in plan.ratings) check(db.trackDao().setLocalRating(id, rating) == 1)
        if (plan.hidden.isNotEmpty()) check(repository.hideTracks(plan.hidden.toList()) == plan.hidden)
        val skipped = plan.skippedChoices + plan.ratingConflicts.size + failed +
            (if (replaceLabels) 0 else plan.pointConflicts.size) +
            (if (ruleAction == "keep") plan.ruleConflicts.size else 0)
        return CatalogResult(catalog.playlistsRestored + smartCount, catalog.favoritesRestored, skipped)
    }
}
