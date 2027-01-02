package app.echo.platform

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import app.echo.android.data.FilePlaylistStore
import app.echo.android.model.library.EchoTrack
import app.echo.android.data.localBrowsePage
import app.echo.android.data.localSearchWindow
import androidx.room.withTransaction
import app.echo.android.data.DocumentTreeTrackScanner
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.EchoSettingsStore
import app.echo.android.data.EchoSharedLocalCatalog
import app.echo.android.data.EchoSharedLocalLibrary
import app.echo.android.data.EmbeddedTagWriter
import app.echo.android.data.LibraryFolderWatchPolicy
import app.echo.android.data.MediaStoreAudioFolder
import app.echo.android.data.MediaStoreTrackScanner
import app.echo.android.data.WatchedLibraryTree
import app.echo.android.data.escapeSqlLikeArgument
import app.echo.android.data.sampleLocalShuffleTrack
import app.echo.android.data.withFolderIgnoredPaths
import app.echo.android.data.toEchoTrack
import app.echo.android.model.library.LibraryScanPhase
import app.echo.android.model.library.LibraryScanProgress
import app.echo.android.model.library.LibrarySource
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.playback.EchoPlaybackCatalog
import app.echo.android.playback.EchoReplayGainScanner
import app.echo.android.playback.EchoReplayGainMeasurement
import app.echo.android.data.forLibraryTree
import app.echo.android.data.ScannedPlaylistRepository
import app.echo.android.model.library.LibraryFolderScanRules
import app.echo.android.model.library.LibraryScanOptions
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoLocalAudioMutation
import androidx.media3.common.Player
import kotlinx.coroutines.cancelAndJoin
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** The application owns one scanner and one Room catalog across Flutter engines. */
internal class LocalLibrary private constructor(private val context: Context) {
    private val resolver = context.contentResolver
    private val settings by lazy { EchoSettingsStore(context) }
    private val database by lazy { EchoLibraryDatabase.create(context) }
    val cueAssociations by lazy { CueAssociations(context) }
    private val repository by lazy {
        EchoLibraryRepository(
            database, MediaStoreTrackScanner(context, cueAssociations::find),
            DocumentTreeTrackScanner(resolver, cueAssociations::find),
            tagWriter = EmbeddedTagWriter(context) { uri, commit ->
                EchoLocalAudioMutation.replace(resolver, uri, commit)
            },
            appContext = context,
        )
    }
    val discovered by lazy { LibraryPlaylistDiscovery(settings, ScannedPlaylistRepository(repository)) }
    suspend fun readScanRules() = settings.libraryScanOptions().toWire()
    private val ruleChanges = Mutex()
    private val importPrefs by lazy { context.getSharedPreferences("echo_import_settings", Context.MODE_PRIVATE) }
    suspend fun saveScanRules(values: Map<String, Any?>) = ruleChanges.withLock {
        settings.setLibraryScanOptions(scanOptions(values))
        importPrefs.edit().putBoolean("durationMigrated", true).apply()
    }

    suspend fun migrateScanDuration(ms: Long) = ruleChanges.withLock {
        require(ms == 0L || ms == 60_000L)
        if (!importPrefs.getBoolean("durationMigrated", false)) {
            settings.migrateLibraryScanDuration(ms)
            importPrefs.edit().putBoolean("durationMigrated", true).apply()
        }
    }

    val tools by lazy { LocalLibraryTools(context, database, repository) }
    val files by lazy { LocalLibraryFiles(resolver, database, repository) }
    val backups by lazy { LocalBackup(context, database, repository, tools, files, trackLyrics, lyricFont) }
    val collections by lazy { LocalCollections(context, database, repository, tools.files) }
    val albums by lazy { LocalAlbumCatalog(database, repository, collections::describe) }
    val lyricSearch by lazy { LocalLyricSearch(context, database, trackLyrics, collections::describe) }
    val lyricFont by lazy { LocalLyricsFont(context, settings) }
    val linkSync by lazy { EchoLocalSync(context, repository) }
    val summary by lazy { LocalLibrarySummary(database) { importPrefs.getLong("lastMediaScanMs", 0L) } }
    val smartRadio by lazy { LocalSmartRadio(context, this, SmartRadioCatalog(database)) }
    private val tagEditor by lazy { LocalTrackTagEditor(repository, resolver) }
    val trackLyrics by lazy {
        LocalTrackLyrics(context) { source -> repository.readEditableFileTags(source, includeExtraTags = false)?.lyrics }
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val state = MutableStateFlow(ScanSnapshot(null, null, LibraryScanProgress()))
    val progress = state.asStateFlow()
    var lastManualResult: ScanSnapshot? = null
        private set

    suspend fun updateLyricsFolder(action: String, uri: Uri? = null, flags: Int = 0): Int {
        val count = trackLyrics.folder.update(action, uri, flags)
        if (action != "status") lyricSearch.folderChanged()
        return count
    }

    private fun publishFinished(snapshot: ScanSnapshot) {
        if (snapshot.progress.phase == LibraryScanPhase.Completed && snapshot.error == null) {
            lyricSearch.rebuild(force = !snapshot.automatic)
        }
        val result = snapshot.withPendingFolderRetries(lastManualResult)
        if (!snapshot.automatic) lastManualResult = result
        state.value = result
    }
    private val folderChanges = Mutex()
    private val tagWrites = Mutex()
    private val replayGainScan = Mutex()
    private val replayGainScanner by lazy { EchoReplayGainScanner(context) }
    private var scanJob: Job? = null
    private var lastMediaStoreScanAt: Long? = null
    private var lastSuccessfulMediaStart: Long? = null
    private var autoScanQuietUntil = 0L
    private val watch = LocalLibraryWatch(context, scope, ::refreshFromWatch)

    private fun playbackBusy(): Boolean {
        val player = EchoPlaybackProcessRuntime.enginePolicyOrNull()?.boundPlayer()
            ?: return EchoPlaybackProcessRuntime.surface.value.isPlaying
        return player.playWhenReady && player.playerError == null &&
            (player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING)
    }

    fun setAutoScan(active: Boolean) {
        watch.setActive(active)
        if (!active && state.value.automatic) scanJob?.cancel()
    }

    suspend fun readLegacyFolderWatch() = settings.watchedFolderRescanEnabled()

    suspend fun readLegacyMseb() = mobileLegacyMseb(settings)

    suspend fun readLegacyAudioSettings() = mobileLegacyAudioSettings(settings)

    private suspend fun refreshFromWatch(includeMediaStore: Boolean) {
        if (includeMediaStore && hasAudioAccess() && settings.watchedLibraryTrees().isEmpty()) {
            // A manual scan started after this event already covers it if that scan succeeds.
            val pendingSince = SystemClock.elapsedRealtime()
            val last = lastMediaStoreScanAt
            if (last != null) delay((last + 10_000L - pendingSince).coerceAtLeast(0L))
            scanWhenIdle(null, mediaChangeAt = pendingSince)
        }
        val granted = readGrants()
        val due = LibraryFolderWatchPolicy.treesDueForAutoScan(
            settings.watchedLibraryTrees().filter { it.uri in granted },
            System.currentTimeMillis(), storageBusy = false, lightweight = true, enabled = true,
        )
        val failed = mutableListOf<WatchedLibraryTree>()
        for (tree in due) {
            val result = scanWhenIdle(tree)
            if (result?.error != null) {
                settings.watchedLibraryTrees().firstOrNull {
                    it.uri == tree.uri && it.lastScanEpochMs == tree.lastScanEpochMs
                }?.let(failed::add)
            }
        }
        if (failed.isNotEmpty()) {
            delay(LibraryFolderWatchPolicy.FailedScanRetryDelayMs)
            for (tree in failed) scanWhenIdle(tree)
        }
    }

    private suspend fun scanWhenIdle(tree: WatchedLibraryTree?, mediaChangeAt: Long? = null): ScanSnapshot? {
        while (true) {
            currentCoroutineContext().ensureActive()
            // Keep this coalesced change pending. A timer tick alone does not trigger MediaStore.
            val quietMs = autoScanQuietUntil - SystemClock.elapsedRealtime()
            if (quietMs > 0L) {
                delay(quietMs)
                continue
            }
            if (scanJob?.isCompleted == false) {
                scanJob?.join()
                continue
            }
            if (playbackBusy() || tagWrites.isLocked) {
                delay(1_200L)
                continue
            }
            if (tree != null || hasAudioAccess()) {
                val folders = settings.watchedLibraryTrees()
                if (tree == null) {
                    if (folders.isNotEmpty() || !hasAudioAccess()) return null
                    if (mediaChangeAt != null && (lastSuccessfulMediaStart ?: -1L) >= mediaChangeAt) return null
                } else {
                    val current = folders.firstOrNull { it.uri == tree.uri } ?: return null
                    if (!current.stillDue(tree, readGrants(), folderStorage.describe(current.documentId).readable)) return null
                }
                if (scanJob?.isCompleted == false || tagWrites.isLocked || playbackBusy() ||
                    SystemClock.elapsedRealtime() < autoScanQuietUntil) continue
                val started = startScan(tree?.documentId, forceMetadataRead = false, automatic = true)
                val running = scanJob ?: return null
                while (running.isActive && !playbackBusy()) {
                    kotlinx.coroutines.withTimeoutOrNull(750L) { running.join() }
                }
                if (running.isActive && playbackBusy()) {
                    running.cancelAndJoin()
                    continue
                }
                return state.value.takeIf { it.id == started.id }
            }
            return null
        }
    }

    val audioPermission: String
        get() = if (Build.VERSION.SDK_INT >= 33) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    fun hasAudioAccess(): Boolean = context.checkSelfPermission(audioPermission) == PackageManager.PERMISSION_GRANTED

    private val folderStorage by lazy { FolderStorage(context) }

    suspend fun folders(): List<Map<String, Any?>> {
        val grants = readGrants()
        val volumes = folderStorage.volumes()
        return settings.watchedLibraryTrees().map { it.toChannel(grants, folderStorage.describe(it.documentId, volumes)) }
    }

    fun excludedPath(uri: Uri) = localFolder(uri).relativePathPrefix.trimEnd('/')

    private data class Selection(val token: String, val uri: Uri, val flags: Int)
    private var selection: Selection? = null

    suspend fun selectFolder(uri: Uri, flags: Int, expected: String?): Map<String, Any?> {
        val folder = localFolder(uri)
        val id = LibraryFolderWatchPolicy.normalizeDocumentId(requireNotNull(folder.documentId))
        if (expected != null && id != expected) throw LibraryFailure("wrongFolder", "Choose the original folder")
        val existing = settings.watchedLibraryTrees().firstOrNull { it.documentId == id }
        val chosen = Selection(UUID.randomUUID().toString(), uri, flags)
        selection = chosen
        return mapOf("token" to chosen.token, "id" to id, "name" to folder.displayName,
            "location" to folderStorage.describe(documentId = id).path,
            "rules" to (existing?.rules ?: newFolderRules).toWire())
    }

    suspend fun confirmFolder(token: String, rules: LibraryFolderScanRules): Map<String, Any?> {
        val chosen = selection?.takeIf { it.token == token } ?: throw LibraryFailure("staleFolder", "Choose the folder again")
        selection = null
        return registerFolder(chosen.uri, chosen.flags, rules)
    }

    suspend fun updateFolderRules(id: String, rules: LibraryFolderScanRules) = folderChanges.withLock {
        val folder = settings.watchedLibraryTrees().firstOrNull { it.documentId == id }
            ?: throw LibraryFailure("folderMissing", "Folder was removed")
        settings.rememberWatchedLibraryTree(folder.uri, id, rules)
    }

    suspend fun registerFolder(uri: Uri, grantFlags: Int, rules: LibraryFolderScanRules? = null): Map<String, Any?> = folderChanges.withLock {
        val folder = localFolder(uri)
        val documentId = requireNotNull(folder.documentId)
        val id = LibraryFolderWatchPolicy.normalizeDocumentId(documentId)
        val folders = settings.watchedLibraryTrees()
        val existing = folders.firstOrNull { it.documentId == id }
        val grants = readGrants()
        if (existing != null && existing.uri != uri.toString() && existing.uri in grants) {
            if (rules != null) settings.rememberWatchedLibraryTree(existing.uri, id, rules)
            return@withLock existing.copy(rules = rules ?: existing.rules).toChannel(grants)
        }
        if (existing == null && folders.size >= LibraryFolderWatchPolicy.MaxTrees) {
            throw LibraryFailure("folderLimit", "Maximum number of music folders reached")
        }

        val needsRead = uri.toString() !in grants
        if (needsRead) resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val writeFlag = Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        val gainedWrite = grantFlags and writeFlag != 0 &&
            resolver.persistedUriPermissions.none { it.uri == uri && it.isWritePermission } &&
            runCatching { resolver.takePersistableUriPermission(uri, writeFlag) }.isSuccess
        var saved = false
        try {
            withContext(NonCancellable) {
                if (rules != null || existing?.uri != uri.toString()) {
                    settings.rememberWatchedLibraryTree(uri.toString(), documentId, rules = rules ?: existing?.rules ?: newFolderRules)
                }
                saved = true
            }
            if (state.value.automatic && state.value.folderId == null) scanJob?.cancelAndJoin()
            settings.watchedLibraryTrees().first { it.documentId == id }.toChannel(readGrants())
        } finally {
            if (!saved) {
                if (needsRead) runCatching { resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                if (gainedWrite) runCatching { resolver.releasePersistableUriPermission(uri, writeFlag) }
            }
        }
    }

    suspend fun forgetFolder(id: String) = folderChanges.withLock {
        // Keep the read grant for previously indexed media, as the legacy catalog does.
        settings.watchedLibraryTrees().firstOrNull { it.documentId == id }?.let {
            settings.removeWatchedLibraryTree(it.uri)
            lastManualResult = lastManualResult?.let { scan -> scan.copy(folderErrors = scan.folderErrors - id) }
            val current = state.value
            if (id in current.folderErrors) state.value = current.copy(folderErrors = current.folderErrors - id)
        }
    }

    suspend fun assignCue(id: String, token: String?) = folderChanges.withLock {
        if (scanJob?.isCompleted == false) throw LibraryFailure("scanBusy", "A scan is already running")
        val row = trackForLyrics(id)
        val folders = if (row.source == LibrarySource.Saf.id) settings.watchedLibraryTrees().map { it.documentId } else emptyList()
        if (row.source == LibrarySource.Saf.id && folders.isEmpty()) throw LibraryFailure("audioPermission", "Folder no longer available")
        withContext(Dispatchers.IO) { cueAssociations.save(row, token) }
        startScan(folders, forceMetadataRead = false, automatic = false)
        Unit
    }

    suspend fun scanLibrary(): ScanSnapshot = folderChanges.withLock {
        val folderIds = settings.watchedLibraryTrees().map { it.documentId }
        startScan(folderIds, forceMetadataRead = false, automatic = false)
    }

    suspend fun startScan(
        folderId: String?,
        forceMetadataRead: Boolean,
        automatic: Boolean = false,
    ): ScanSnapshot = startScan(listOfNotNull(folderId), forceMetadataRead, automatic)

    private suspend fun startScan(
        folderIds: List<String>,
        forceMetadataRead: Boolean,
        automatic: Boolean,
    ): ScanSnapshot {
        if (!automatic && state.value.automatic) scanJob?.cancelAndJoin()
        if (scanJob?.isCompleted == false) throw LibraryFailure("scanBusy", "A scan is already running")
        if (tagWrites.isLocked) throw LibraryFailure("tagWriteBusy", "A song's tags are being saved")
        if (folderIds.isEmpty() && !hasAudioAccess()) {
            throw LibraryFailure("audioPermission", "Audio library access is required")
        }
        if (folderIds.isEmpty()) lastMediaStoreScanAt = SystemClock.elapsedRealtime()
        val started = ScanSnapshot(
            UUID.randomUUID().toString(), folderIds.singleOrNull(),
            LibraryScanProgress(phase = LibraryScanPhase.Preparing), automatic = automatic,
            folderCount = folderIds.size,
        )
        state.value = started
        scanJob = scope.launch {
            try {
                val result = if (folderIds.size > 1) {
                    scanRegisteredFolders(started, folderIds)
                } else {
                    scanOneSource(started.folderId, forceMetadataRead, automatic) { progress ->
                        state.value = started.copy(progress = progress)
                    }
                }
                currentCoroutineContext().ensureActive()
                if (folderIds.isEmpty() && result.progress.phase == LibraryScanPhase.Completed && result.error == null) {
                    lastSuccessfulMediaStart = lastMediaStoreScanAt
                    importPrefs.edit().putLong("lastMediaScanMs", System.currentTimeMillis()).apply()
                }
                publishFinished(started.copy(progress = result.progress, error = result.error, folderErrors = result.folderErrors))
            } catch (cancelled: CancellationException) {
                finishScan(LibraryScanPhase.Cancelled)
                throw cancelled
            } catch (error: LibraryFailure) {
                finishScan(LibraryScanPhase.Error, error.code)
            } catch (_: SecurityException) {
                finishScan(LibraryScanPhase.Error, if (folderIds.isEmpty()) "audioPermission" else "folderPermission")
            } catch (_: Exception) {
                finishScan(LibraryScanPhase.Error, "scanFailed")
            }
        }
        return started
    }

    private data class ScanResult(
        val progress: LibraryScanProgress,
        val error: String?,
        val folderErrors: Map<String, String> = emptyMap(),
    )

    private suspend fun scanRegisteredFolders(started: ScanSnapshot, folderIds: List<String>): ScanResult {
        var combined = LibraryScanProgress()
        var completed = 0
        val failures = linkedMapOf<String, String>()
        for ((index, folderId) in folderIds.withIndex()) {
            currentCoroutineContext().ensureActive()
            val active = started.copy(folderId = folderId, folderIndex = index + 1, folderErrors = failures.toMap())
            state.value = active.copy(progress = combined.addFolderProgress(started.progress))
            val result = try {
                scanOneSource(folderId, forceMetadataRead = false, automatic = false) { progress ->
                    state.value = active.copy(progress = combined.addFolderProgress(progress))
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: LibraryFailure) {
                failures[folderId] = error.code
                continue
            } catch (_: SecurityException) {
                failures[folderId] = "folderPermission"
                continue
            } catch (_: Exception) {
                failures[folderId] = "scanFailed"
                continue
            }
            combined = combined.addFolderProgress(result.progress)
            if (result.progress.phase == LibraryScanPhase.Completed) completed++
            if (result.error != null) failures[folderId] = result.error
            else if (result.progress.playlistImportPartial) failures[folderId] = "partialPlaylists"
        }
        val phase = if (completed > 0) LibraryScanPhase.Completed else LibraryScanPhase.Error
        val firstError = failures.values.firstOrNull { it != "partialPlaylists" }
        val error = if (firstError != null && completed > 0) "partialScan" else firstError
        return ScanResult(combined.copy(phase = phase, isCompleted = true), error, failures)
    }

    private suspend fun scanOneSource(
        folderId: String?,
        forceMetadataRead: Boolean,
        automatic: Boolean,
        onProgress: (LibraryScanProgress) -> Unit,
    ): ScanResult {
        val folders = settings.watchedLibraryTrees()
        if (automatic && folderId == null && folders.isNotEmpty()) {
            return ScanResult(LibraryScanProgress(phase = LibraryScanPhase.Cancelled, isCompleted = true), null)
        }
        val folder = folderId?.let { id ->
            folders.firstOrNull { it.documentId == id }
                ?: throw LibraryFailure("folderMissing", "Music folder is not registered")
        }
        val savedOptions = settings.libraryScanOptions()
        val options = if (folder == null) savedOptions.withFolderIgnoredPaths(folders)
            else savedOptions.forLibraryTree(folder, folders)
        val updates = if (folder == null) {
            repository.refreshMediaStoreSnapshot(
                options = options,
                removeExcludedFromLibrary = !automatic,
                canReconcile = { hasAudioAccess() },
            )
        } else {
            if (!folderStorage.describe(folder.documentId).readable) {
                throw LibraryFailure("storageOffline", "Reconnect the storage and retry")
            }
            if (folder.uri !in readGrants()) {
                throw LibraryFailure("folderPermission", "Music folder access is required")
            }
            val source = localFolder(Uri.parse(folder.uri))
            repository.refreshDocumentTreeSnapshot(
                treeUri = requireNotNull(source.treeUri),
                relativePathPrefix = source.relativePathPrefix,
                options = options,
                removeExcludedFromLibrary = !automatic,
                forceMetadataRead = forceMetadataRead,
                canReconcile = {
                    val current = settings.watchedLibraryTrees()
                    val owner = current.firstOrNull { it.uri == folder.uri }
                    owner != null && (!automatic || owner.rules.watch) &&
                        owner.documentId == folder.documentId &&
                        savedOptions.forLibraryTree(owner, current) == options &&
                        folderStorage.describe(owner.documentId).readable && owner.uri in readGrants()
                },
            )
        }
        var terminal: LibraryScanProgress? = null
        updates.collect { snapshot ->
            if (snapshot.isCompleted) terminal = snapshot else onProgress(snapshot)
        }
        var result = checkNotNull(terminal)
        if (folder != null) {
            result = finishFolderScan(folder, options, result, onProgress)
        }
        val error = when {
            (result.phase == LibraryScanPhase.Error || result.error != null) && folder != null &&
                !folderStorage.describe(folder.documentId).readable -> "storageOffline"
            result.phase == LibraryScanPhase.Error && folder != null && folder.uri !in readGrants() -> "folderPermission"
            result.phase == LibraryScanPhase.Error && folder == null && !hasAudioAccess() -> "audioPermission"
            result.phase == LibraryScanPhase.Error -> "scanFailed"
            result.error != null -> "partialScan"
            else -> null
        }
        return ScanResult(result, error)
    }

    private suspend fun finishFolderScan(
        folder: WatchedLibraryTree,
        options: LibraryScanOptions,
        progress: LibraryScanProgress,
        onProgress: (LibraryScanProgress) -> Unit,
    ): LibraryScanProgress {
        val result = if (progress.phase == LibraryScanPhase.Completed && progress.error == null &&
            (folder.rules.importITunes || folder.rules.importOtherPlaylists)) {
            onProgress(progress.copy(phase = LibraryScanPhase.WritingDatabase, importingPlaylists = true, isCompleted = false))
            val (count, partial) = try {
                discovered.repository.importNew(folder.uri, options, folder.rules)
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { 0 to true }
            progress.copy(importedPlaylistCount = count, playlistImportPartial = partial)
        } else {
            progress
        }
        val succeeded = result.phase == LibraryScanPhase.Completed && result.error == null
        settings.markWatchedLibraryTreeScanned(folder.uri, System.currentTimeMillis(), succeeded)
        return result
    }

    fun cancelScan(scanId: String): Boolean {
        val job = scanJob ?: return false
        if (!job.isActive || state.value.id != scanId || !state.value.progress.isScanning) return false
        autoScanQuietUntil = SystemClock.elapsedRealtime() + LibraryFolderWatchPolicy.AutoRescanMinIntervalMs
        job.cancel()
        return true
    }

    suspend fun trackIndex(trackId: String, query: String, options: LocalBrowseOptions): Int =
        repository.localTrackIndex(trackId, query, options.sort, options.filter) ?: -1

    suspend fun tracks(
        query: String, offset: Int, limit: Int, options: LocalBrowseOptions?, knownCount: Int? = null,
    ): Map<String, Any?> {
        val (rows, count) = if (options != null) {
            database.localBrowsePage(query, offset, limit, options.sort, options.filter, knownCount)
        } else database.withTransaction {
            val dao = database.trackDao()
            val pattern = "%${escapeSqlLikeArgument(query)}%"
            dao.sharedLocalTracks(query, pattern, limit, offset) to dao.sharedLocalTrackCount(query, pattern)
        }
        val next = offset.toLong() + rows.size
        return mapOf(
            "tracks" to collections.describe(rows),
            "totalCount" to count,
            "nextOffset" to next.takeIf { it < count },
        )
    }

    suspend fun searchTracks(query: String, offset: Int, limit: Int): Map<String, Any?> {
        val rows = database.localSearchWindow(query, offset, limit + 1)
        return mapOf(
            "tracks" to collections.describe(rows.take(limit)),
            "totalCount" to offset.toLong() + rows.size,
            "nextOffset" to (offset.toLong() + limit).takeIf { rows.size > limit },
        )
    }

    suspend fun playbackTracks(ids: List<String>) = repository.tracksByIds(ids).filter {
        it.source == LibrarySource.MediaStore || it.source == LibrarySource.Saf
    }

    suspend fun queueTrackMap(ids: List<String>): Map<String, EchoTrack> {
        val normal = ids.distinct().filterNot(FilePlaylistStore::ownsTrack).chunked(256).flatMap { playbackTracks(it) }
        val privateIds = ids.filter(FilePlaylistStore::ownsTrack)
        val fileTracks = tools.files.tracks(privateIds).map { it.toEchoTrack() }
        val preferred = tools.versions.resolvePreferredTrackVersions(normal) { false }
        return normal.map { it.id }.zip(preferred).toMap() + fileTracks.associateBy { it.id }
    }

    suspend fun queueTracks(ids: List<String>) = queueTrackMap(ids).let { rows -> ids.mapNotNull(rows::get) }

    suspend fun nextSongPage(query: String, options: LocalBrowseOptions, after: app.echo.android.data.LibrarySongQueuePage.Cursor) =
        repository.queueAroundTrack(query, after.lastTrackId, sort = options.sort, filter = options.filter, after = after, limit = 100)

    val playbackCatalog: EchoPlaybackCatalog = object : EchoPlaybackCatalog by
        app.echo.android.library.EchoLibraryPlaybackCatalog(database, context, {
            EchoBroadcastLibrary.get(context).radio.load()
        }) {
        override suspend fun shuffleLocalTrack(currentId: String, recentIds: List<String>) =
            database.trackDao().sampleLocalShuffleTrack(currentId, recentIds, repeatSingleTrack = true)

        override fun localShuffleCatalogChanges() = database.invalidationTracker
            .createFlow("library_tracks", "library_hidden_tracks").map { Unit }
    }

    val playbackSessionStore by lazy {
        LocalPlaybackSessionStore(context, this, settings) { ids ->
            ids.distinct().chunked(256).flatMap { database.hiddenTrackDao().hiddenIds(it) }.toSet()
        }
    }

    suspend fun readTrackDetails(trackId: String): Map<String, Any?>? {
        val track = repository.trackById(trackId) ?: return null
        return collections.describe(listOf(track)).single() + mapOf(
            "genre" to track.genre,
            "composer" to track.composer,
            "sizeBytes" to track.sizeBytes,
        )
    }

    suspend fun readTrackTags(trackId: String) = tagEditor.read(trackId)

    suspend fun trackForLyrics(trackId: String) = repository.trackForLyrics(trackId)?.takeIf {
        it.source == LibrarySource.MediaStore.id || it.source == LibrarySource.Saf.id
    } ?: throw LibraryFailure("trackMissing", "The song is no longer in the local library")

    val care by lazy { LibraryCare(repository, trackLyrics) }

    suspend fun applyCare(id: String, revision: String, patch: Map<String, Any?>) = tagWrites.withLock {
        if (scanJob?.isCompleted == false) throw LibraryFailure("scanBusy", "Wait for the current scan to finish")
        care.apply(trackForLyrics(id), revision, patch)
    }

    suspend fun saveTrackTags(trackId: String, patch: Map<String, Any?>) = tagWrites.withLock {
        if (scanJob?.isCompleted == false) throw LibraryFailure("scanBusy", "Wait for the current scan to finish")
        tagEditor.save(trackId, patch)
    }

    suspend fun analyzeReplayGain(trackId: String): EchoReplayGainMeasurement {
        if (!replayGainScan.tryLock()) throw LibraryFailure("replayGainBusy", "A track is already being analyzed")
        try {
            val track = playbackTracks(listOf(trackId)).singleOrNull()
                ?.takeUnless { CueSheetPolicy.isCueTrackId(it.id) }
                ?: throw LibraryFailure("replayGainNotLocal", "This requires a whole local audio file")
            return withContext(Dispatchers.IO) {
                replayGainScanner.scanTrack(track.uri, track.mimeType)
                    ?: throw LibraryFailure("replayGainDecodeFailed", "Could not analyze this audio file")
            }
        } finally {
            replayGainScan.unlock()
        }
    }

    suspend fun writeReplayGain(trackId: String, gainDb: Float, opus: Boolean) = tagWrites.withLock {
        if (scanJob?.isCompleted == false) throw LibraryFailure("scanBusy", "Wait for the current scan to finish")
        if (opus) {
            val signed = kotlin.math.round((gainDb - 5f) * 256f).toInt().toString()
            return@withLock tagEditor.save(trackId, mapOf("extraTags" to mapOf(
                "REPLAYGAIN_TRACK_GAIN" to emptyList<String>(),
                "REPLAYGAIN_TRACK_PEAK" to emptyList<String>(),
                "R128_TRACK_GAIN" to listOf(signed),
            ))).fileWrite
        }
        withContext(Dispatchers.IO) { repository.writeReplayGainTrackGain(trackId, gainDb) }
    }

    suspend fun analyzeAlbumReplayGain(ids: List<String>): Map<String, Any> {
        require(ids.isNotEmpty() && ids.size <= 500 && ids.distinct().size == ids.size)
        if (!replayGainScan.tryLock()) throw LibraryFailure("replayGainBusy", "A song is already being analyzed")
        try {
            return withContext(Dispatchers.IO) {
                val tracks = playbackTracks(ids).associateBy { it.id }
                val measurements = ids.map { id ->
                    val track = tracks[id]?.takeUnless { CueSheetPolicy.isCueTrackId(it.id) ||
                        it.clipStartMs > 0 || it.clipEndMs > 0 }
                        ?: throw LibraryFailure("replayGainNotLocal", "Album analysis requires whole local files")
                    replayGainScanner.scanTrack(track.uri, track.mimeType)
                        ?: throw LibraryFailure("replayGainDecodeFailed", "Could not analyze " + track.title)
                }
                val album = EchoReplayGainMeasurement.album(measurements)
                mapOf(
                    "albumGain" to album.gainDb().toDouble(),
                    "albumPeak" to album.peak,
                    "tracks" to ids.zip(measurements).map { (id, measurement) ->
                        mapOf("id" to id, "gain" to measurement.gainDb().toDouble(),
                            "peak" to measurement.peak, "opus" to measurement.opus)
                    },
                )
            }
        } finally {
            replayGainScan.unlock()
        }
    }

    suspend fun indexedMovements(uri: Uri): List<EchoTrack> {
        val prefix = uri.toString() + "#echo-cue="
        return database.trackDao().queryTracks(androidx.sqlite.db.SimpleSQLiteQuery(
            "SELECT * FROM visible_library_tracks WHERE source IN ('mediastore','saf') " +
                "AND contentUri >= ? AND contentUri < ? AND substr(contentUri,1,length(?)) = ? ORDER BY clipStartMs LIMIT 4096",
            arrayOf(prefix, prefix + "\uffff", prefix, prefix))).map { it.toEchoTrack() }
    }

    suspend fun indexedAudio(uri: Uri) = repository.trackByContentUri(uri.toString())?.toEchoTrack()
        ?.takeIf { it.source == LibrarySource.MediaStore || it.source == LibrarySource.Saf }

    fun persistIncomingArtwork(bytes: ByteArray?) = repository.persistIncomingArtwork(bytes)

    fun sharedTracks() = EchoSharedLocalLibrary(database)

    fun sharedCatalog() = EchoSharedLocalCatalog(database)

    private fun finishScan(phase: LibraryScanPhase, error: String? = null) {
        val current = state.value
        publishFinished(current.copy(
            progress = current.progress.copy(phase = phase, currentTitle = null, isCompleted = true),
            error = error,
        ))
    }

    private fun readGrants(): Set<String> = resolver.persistedUriPermissions.asSequence()
        .filter { it.isReadPermission }.map { it.uri.toString() }.toSet()

    private fun localFolder(uri: Uri): MediaStoreAudioFolder {
        val folder = MediaStoreAudioFolder.fromTreeUri(uri)
        if (uri.authority != "com.android.externalstorage.documents" || folder?.treeUri == null) {
            throw LibraryFailure("unsupportedFolder", "Choose a folder on the device or removable storage")
        }
        return folder
    }

    private fun WatchedLibraryTree.toChannel(
        readGrants: Set<String>, location: FolderStorage.Location = folderStorage.describe(documentId),
    ): Map<String, Any?> = mapOf(
        "location" to location.path, "storageAvailable" to location.readable,
        "id" to documentId,
        "name" to (MediaStoreAudioFolder.fromTreeUri(Uri.parse(uri))?.displayName ?: documentId),
        "hasAccess" to (uri in readGrants), "rules" to rules.toWire(),
        "lastScanAtMs" to lastScanEpochMs.takeIf { it > 0 },
        "lastAttemptFailed" to (lastScanAttemptEpochMs > lastScanEpochMs),
    )

    companion object {
        // Flutter plugin registration and method handlers run on Android's main thread.
        private var instance: LocalLibrary? = null
        fun get(context: Context): LocalLibrary = instance ?: LocalLibrary(context.applicationContext).also { instance = it }
    }
}

internal class LibraryFailure(val code: String, message: String) : Exception(message)
