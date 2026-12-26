package app.echo.platform

import android.content.Context
import android.net.Uri
import androidx.room.withTransaction
import app.echo.android.data.EchoBackupCodec
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.migrateLegacyBookmarkRanges
import app.echo.android.data.archivedSelections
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
    private val playlistStyles = BackupPlaylistAppearance(context, database)
    private val writes = Mutex()
    private var pending: Plan? = null

    private data class Plan(
        val session: String, val document: EchoBackupDocument, val settings: Map<String, Any>,
        val catalog: CatalogPlan, val choices: List<TrackChoice>, val files: FilePreview, val personal: MatchedExtras,
        val appearance: PreparedAppearance, val styles: PlaylistStyles,
    ) {
        fun counts() = mapOf(
            "session" to session,
            "playlists" to document.playlists.size + files.restorable,
            "separatePlaylists" to catalog.playlists.count { it.separate } + files.separate,
            "favorites" to document.favorites.size, "history" to document.history.size,
            "matched" to catalog.matches.values.count { it != null }, "missing" to catalog.missing,
            "hidden" to catalog.hidden.size, "ratings" to catalog.ratings.size,
            "ruleConflicts" to catalog.ruleConflicts.size, "pointConflicts" to catalog.pointConflicts.size,
            "settings" to settings.size, "clips" to personal.clips.size, "albums" to personal.albums.size,
            "lyrics" to personal.lyrics.size, "unavailableFiles" to files.missing, "skipped" to personal.skipped + catalog.skipped + files.skipped,
            "appearance" to appearance.count + styles.covers, "skippedAssets" to appearance.skipped + styles.skipped,
        )
    }

    suspend fun export(uri: Uri, prefs: Map<String, Any>) = withContext(Dispatchers.IO) {
        writes.withLock {
            repository.migrateLegacyBookmarkRanges()
            val assets = appearance.export(prefs)
            val (personal, lyrics) = extras.export()
            val playlistIds = mutableListOf<String>()
            val (document, fileLists, choices) = database.withTransaction {
                val archived = repository.archivedSelections()
                val document = EchoBackupDocument(
                    exportedAtEpochMs = System.currentTimeMillis(),
                    playlists = repository.exportBackupPlaylists(archived) { playlistIds.add(it) },
                    favorites = repository.exportBackupFavorites(archived),
                    bookmarks = repository.exportBackupBookmarks(), history = repository.exportListeningHistory(),
                    lyrics = lyrics, assets = assets.keys.toList(),
                )
                Triple(document, lists.export(), catalog.exportChoices(archived))
            }
            for (i in 0 until fileLists.length()) playlistIds.add(fileLists.getJSONObject(i).getString("sourceId"))
            val styles = playlistStyles.export(playlistIds)
            val metadata = encodeBackupPayload(document, prefs, fileLists, personal.encodeClips(), personal.encodeAlbums(),
                choices, styles.rows)
            val output = resolver.openOutputStream(uri, "wt")
                ?: throw LibraryFailure("documentUnavailable", "Cannot create backup")
            output.use { writeBackupArchive(it, metadata, assets.mapKeys { entry -> entry.key.entry } + styles.assets) }
        }
    }

    suspend fun prepare(source: Uri): Map<String, Any> = withContext(Dispatchers.IO) {
        writes.withLock {
            pending = null
            try {
                val archive = resolver.openInputStream(source)?.use { readBackupArchive(it) }
                    ?: throw LibraryFailure("documentUnavailable", "Cannot open backup")
                val (document, payload) = decodeBackupPayload(archive.metadata)
                val extra = BackupExtras.decode(payload)
                val choices = decodeTrackChoices(payload)
                val summary = catalog.preview(document, choices, buildSet {
                    extra.clips.forEach { add(it.track) }
                    document.lyrics.forEach { add(it.track) }
                    document.history.forEach { add(it.track) }
                })
                val personal = extras.match(extra, document.lyrics, summary.related)
                val files = lists.preview(payload)
                val styles = playlistStyles.prepare(payload, archive.assets, document.playlists.size + files.lists.size)
                val plan = Plan(UUID.randomUUID().toString(), document, preferences(payload, document), summary, choices,
                    files, personal, appearance.prepare(document.assets, archive.assets), styles)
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

    private fun preferences(payload: JSONObject, document: EchoBackupDocument): Map<String, Any> = buildMap {
        val settings = payload.optJSONObject("mobileSettings")
        if (settings == null) {
            // Only migrate stable semantic values. Do not copy Android-specific identifiers or paths.
            when (document.settings.themeMode) {
                "dark" -> put("theme", "深色")
                "light" -> put("theme", "浅色")
                "system" -> put("theme", "跟随系统")
            }
            document.settings.appLanguage?.takeIf { it in setOf("zh", "zh-Hant", "ja", "en", "system") }
                ?.let { put("language", it) }
            return@buildMap
        }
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
            val created = mutableListOf<java.io.File>()
            val destinations = mutableMapOf<Int, String>()
            var committed = false
            val result = try {
                lists.withGrants(plan.files, ready) {
                    database.withTransaction {
                        lists.checkCurrent(plan.files)
                        val applied = catalog.apply(document, plan.choices, plan.catalog, ruleAction, replaceLabels, destinations)
                        val history = repository.restoreListeningHistory(document.history, plan.catalog.related)
                        for (list in restored) tools.files.restore(list.name, list.tracks,
                            list.destination.target?.id, list.destination.createId, planned = true) {
                            destinations[document.playlists.size + list.index] = it
                        }
                        val skipped = playlistStyles.apply(plan.styles, destinations, created)
                        for (album in plan.personal.albums) repository.setLikedAlbum(album, true)
                        mapOf("playlists" to applied.playlists + restored.size, "favorites" to applied.favorites,
                            "history" to history, "missing" to plan.catalog.missing, "skipped" to applied.skipped + skipped)
                    }.also { committed = true }
                }
            } finally {
                if (!committed) created.forEach { it.delete() }
            }
            pending = null
            val prefs = plan.settings.toMutableMap()
            val skipped = result.getValue("skipped") + ready.sumOf { it.total - it.tracks.size } + plan.files.skipped + plan.personal.skipped +
                extras.restoreSelections(plan.personal) + appearance.restore(plan.appearance, prefs)
            result + mapOf("settings" to prefs, "skipped" to skipped, "font" to (plan.appearance.font != null))
        }
    }

    suspend fun discard(session: String?) = writes.withLock {
        if (pending?.session == session) pending = null
    }
}
