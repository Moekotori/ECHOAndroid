package app.echo.platform

import android.content.Context
import android.net.Uri
import androidx.room.withTransaction
import app.echo.android.data.EchoBackupCodec
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.migrateLegacyBookmarkRanges
import app.echo.android.data.exportBackupBookmarks
import app.echo.android.data.exportListeningHistory
import app.echo.android.data.restoreListeningHistory
import app.echo.android.model.backup.EchoBackupDocument
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** One immutable preview per selection. Only the confirming engine may apply it. */
internal class LocalBackup(
    context: Context,
    private val database: EchoLibraryDatabase,
    private val repository: EchoLibraryRepository,
    private val tools: LocalLibraryTools,
    files: LocalLibraryFiles,
    lyrics: LocalTrackLyrics,
    font: LocalLyricsFont,
) {
    private val resolver = context.contentResolver
    private val catalog = BackupCatalog(database, repository)
    private val lists = BackupFileLists(resolver, database, tools.files)
    private val extras = BackupLibraryExtras(database, repository, tools, lyrics)
    private val appearance = BackupAppearance(context, files, font)
    private val writes = Mutex()
    private var pending: Plan? = null

    private data class Plan(
        val session: String, val document: EchoBackupDocument, val settings: Map<String, Any>,
        val catalog: CatalogPlan, val choices: List<TrackChoice>, val files: FilePreview, val personal: MatchedExtras,
        val appearance: PreparedAppearance,
    ) {
        fun counts() = mapOf(
            "session" to session,
            "playlists" to document.playlists.size + files.restorable,
            "favorites" to document.favorites.size, "history" to document.history.size,
            "matched" to catalog.matches.values.count { it != null }, "missing" to catalog.missing,
            "hidden" to catalog.hidden.size, "ratings" to catalog.ratings.size,
            "ruleConflicts" to catalog.ruleConflicts.size, "pointConflicts" to catalog.pointConflicts.size,
            "settings" to settings.size, "clips" to personal.clips.size, "albums" to personal.albums.size,
            "lyrics" to personal.lyrics.size, "unavailableFiles" to files.missing, "skipped" to personal.skipped + catalog.skipped,
            "appearance" to appearance.count, "skippedAssets" to appearance.skipped,
        )
    }

    suspend fun export(uri: Uri, prefs: Map<String, Any>) = withContext(Dispatchers.IO) {
        writes.withLock {
            repository.migrateLegacyBookmarkRanges()
            val assets = appearance.export(prefs)
            val (personal, lyrics) = extras.export()
            val (document, fileLists, choices) = database.withTransaction {
                val document = EchoBackupDocument(
                    exportedAtEpochMs = System.currentTimeMillis(),
                    playlists = repository.exportBackupPlaylists(), favorites = repository.exportBackupFavorites(),
                    bookmarks = repository.exportBackupBookmarks(), history = repository.exportListeningHistory(),
                    lyrics = lyrics, assets = assets.keys.toList(),
                )
                Triple(document, lists.export(), catalog.exportChoices())
            }
            val metadata = encodeBackupPayload(document, prefs, fileLists, personal.encodeClips(), personal.encodeAlbums(), choices)
            val output = resolver.openOutputStream(uri, "wt")
                ?: throw LibraryFailure("documentUnavailable", "Cannot create backup")
            output.use { writeBackupArchive(it, metadata, assets.mapKeys { entry -> entry.key.entry }) }
        }
    }

    suspend fun prepare(source: Uri): Map<String, Any> = withContext(Dispatchers.IO) {
        writes.withLock {
            pending = null
            try {
                val archive = resolver.openInputStream(source)?.use { readBackupArchive(it) }
                    ?: throw LibraryFailure("documentUnavailable", "Cannot open backup")
                val (document, payload) = decodeBackupPayload(archive.metadata)
                val personal = extras.match(BackupExtras.decode(payload), document.lyrics)
                val choices = decodeTrackChoices(payload)
                val summary = catalog.preview(document, choices)
                val plan = Plan(UUID.randomUUID().toString(), document, preferences(payload), summary, choices,
                    lists.preview(payload), personal, appearance.prepare(document.assets, archive.assets))
                pending = plan
                plan.counts()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: org.json.JSONException) {
                throw LibraryFailure("backupInvalid", "Invalid backup data")
            } catch (_: IllegalArgumentException) {
                throw LibraryFailure("backupInvalid", "Unsupported backup data")
            }
        }
    }

    private fun preferences(payload: JSONObject): Map<String, Any> = buildMap {
        val settings = payload.optJSONObject("mobileSettings") ?: return@buildMap
        for (key in settings.keys()) {
            // Old backups contain only a filename. Never adopt a stale or untrusted local path.
            if (key in setOf("bgImage", "bgIntroImage", "linkSavedDevices") || EchoBackupCodec.isForbiddenKey(key)) continue
            backupSettingValue(settings.opt(key))?.let { put(key, it) }
        }
    }

    private fun selected(session: String?) = pending?.takeIf { it.session == session }
        ?: throw LibraryFailure("backupChanged", "Preview the backup again")

    suspend fun relink(session: String, tree: Uri) = withContext(Dispatchers.IO) {
        writes.withLock {
            val plan = selected(session)
            val updated = plan.copy(files = lists.relink(plan.files, tree))
            pending = updated
            updated.counts()
        }
    }

    suspend fun restore(session: String?, ruleAction: String = "keep", replaceLabels: Boolean = false): Map<String, Any> = withContext(Dispatchers.IO) {
        writes.withLock {
            val plan = selected(session)
            val document = plan.document
            val ready = lists.read(plan.files)
            val restored = ready.filter { it.total == 0 || it.tracks.isNotEmpty() }
            val result = lists.withGrants(plan.files, ready) {
                database.withTransaction {
                    val applied = catalog.apply(document, plan.choices, plan.catalog, ruleAction, replaceLabels)
                    val history = repository.restoreListeningHistory(document.history)
                    for (list in restored) tools.files.restore(list.name, list.tracks)
                    for (album in plan.personal.albums) repository.setLikedAlbum(album, true)
                    mapOf("playlists" to applied.playlists + restored.size, "favorites" to applied.favorites,
                        "history" to history, "missing" to plan.catalog.missing, "skipped" to applied.skipped)
                }
            }
            pending = null
            val prefs = plan.settings.toMutableMap()
            val skipped = result.getValue("skipped") + ready.sumOf { it.total - it.tracks.size } + plan.personal.skipped +
                extras.restoreSelections(plan.personal) + appearance.restore(plan.appearance, prefs)
            result + mapOf("settings" to prefs, "skipped" to skipped, "font" to (plan.appearance.font != null))
        }
    }

    suspend fun discard(session: String?) = writes.withLock {
        if (pending?.session == session) pending = null
    }
}
