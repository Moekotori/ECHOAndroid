package app.echo.android

import app.echo.android.model.library.LibraryScanOptions
import app.echo.android.model.library.LibraryFolderScanRules
import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import androidx.paging.PagingData
import androidx.paging.cachedIn
import androidx.paging.map
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.EchoSettingsStore
import app.echo.android.data.EmbeddedTagWriteResult
import app.echo.android.data.LibraryFolderWatchPolicy
import app.echo.android.data.TrackMetadataUpdateResult
import app.echo.android.data.LibraryScanPolicy
import app.echo.android.data.LibraryHomeRecommendationPolicy
import app.echo.android.data.LocalLibrarySearchResults
import app.echo.android.data.MediaStoreAudioFolder
import app.echo.android.data.ScannedPlaylistRepository
import app.echo.android.data.observeDocumentTreeChanges
import app.echo.android.data.skipManagedFolders
import app.echo.android.data.withFolderIgnoredPaths
import app.echo.android.data.JellyfinEndpoint
import app.echo.android.data.SubsonicEndpoint
import app.echo.android.data.WebDavEndpoint
import app.echo.android.data.toAlbumSummary
import app.echo.android.data.toEchoTrack
import app.echo.android.data.toListenSeed
import app.echo.android.model.library.AlbumSortMode
import app.echo.android.model.library.AlbumSummary
import app.echo.android.model.library.LibrarySource
import app.echo.android.model.library.ArtistSortMode
import app.echo.android.model.library.ArtistSummary
import app.echo.android.model.library.FolderSortMode
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.library.EchoPlaylist
import app.echo.android.model.library.EchoTrackMetadataUpdate
import app.echo.android.model.library.FolderSummary
import app.echo.android.model.error.EchoErrorLog
import app.echo.android.model.error.EchoErrorSource
import app.echo.android.model.library.LibraryScanPhase
import app.echo.android.model.library.LibraryScanProgress
import app.echo.android.model.library.LibraryStats
import app.echo.android.model.library.LibraryTrackSortMode
import app.echo.android.model.library.LibraryTrackFilter
import app.echo.android.model.settings.EchoEffectivePerformanceMode
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOn
import app.echo.android.ui.home.rediscoverHomeAlbums
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.delay
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.milliseconds

@OptIn(ExperimentalCoroutinesApi::class, FlowPreview::class)
@Suppress("SpellCheckingInspection")
internal class LibraryController(
    private val repository: EchoLibraryRepository,
    private val scope: CoroutineScope,
    private val settingsStore: EchoSettingsStore,
    private val resolver: ContentResolver,
    private val appContext: Context,
    private val scannedPlaylists: () -> ScannedPlaylistRepository,
) {
    private val listSharingStarted = SharingStarted.WhileSubscribed(5_000L)
    private val _libraryQuery = MutableStateFlow("")
    val libraryQuery: StateFlow<String> = _libraryQuery.asStateFlow()
    private val _trackSortMode = MutableStateFlow(LibraryTrackSortMode.Title)
    val trackSortMode: StateFlow<LibraryTrackSortMode> = _trackSortMode.asStateFlow()
    private val _trackFilter = MutableStateFlow(LibraryTrackFilter())
    val trackFilter: StateFlow<LibraryTrackFilter> = _trackFilter.asStateFlow()
    private val _albumSortMode = MutableStateFlow(AlbumSortMode.Title)
    val albumSortMode: StateFlow<AlbumSortMode> = _albumSortMode.asStateFlow()
    private val _artistSortMode = MutableStateFlow(ArtistSortMode.Name)
    val artistSortMode: StateFlow<ArtistSortMode> = _artistSortMode.asStateFlow()
    private val _folderSortMode = MutableStateFlow(FolderSortMode.Path)
    val folderSortMode: StateFlow<FolderSortMode> = _folderSortMode.asStateFlow()
    private val _scanState = MutableStateFlow(LibraryScanProgress())
    val scanState: StateFlow<LibraryScanProgress> = _scanState.asStateFlow()
    private val _remoteScanState = MutableStateFlow(LibraryScanProgress())
    val remoteScanState: StateFlow<LibraryScanProgress> = _remoteScanState.asStateFlow()

    private var playbackOccupiesStorage: () -> Boolean = { false }
    private var mediaStoreObserver: app.echo.android.data.MediaStoreLibraryObserver? = null
    private var libraryForeground = false
    private var folderChangeObserverJob: Job? = null
    private var watchedFolderChangePending = false

    private val libraryMutationInProgress: Flow<Boolean> =
        combine(_scanState, _remoteScanState) { local, remote ->
            local.isScanning || remote.isScanning
        }.distinctUntilChanged()

    private val debouncedLibraryQuery: Flow<String> =
        _libraryQuery
            .map(String::trim)
            .debounce(300.milliseconds)
            .distinctUntilChanged()

    val tracks: Flow<PagingData<EchoTrack>> =
        combine(debouncedLibraryQuery, _trackSortMode, _trackFilter) { query, sort, filter -> Triple(query, sort, filter) }
            .flatMapLatest { (query, sort, filter) -> repository.pagedTracks(query, sort, filter) }
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }
            .cachedIn(scope)

    val albums: Flow<PagingData<AlbumSummary>> =
        combine(debouncedLibraryQuery, _albumSortMode) { query, sort -> query to sort }
            .flatMapLatest { (query, sort) -> repository.pagedAlbums(query, sort) }
            .cachedIn(scope)

    val remoteAlbums: Flow<PagingData<AlbumSummary>> =
        combine(debouncedLibraryQuery, _albumSortMode) { query, sort -> query to sort }
            .flatMapLatest { (query, sort) -> repository.pagedRemoteAlbums(query, sort) }
            .cachedIn(scope)

    val artists: Flow<PagingData<ArtistSummary>> =
        combine(debouncedLibraryQuery, _artistSortMode,
            settingsStore.appSettings.map { it.libraryLayout.showAlbumArtists }.distinctUntilChanged(),
        ) { query, sort, albumArtists -> Triple(query, sort, albumArtists) }
            .flatMapLatest { (query, sort, albumArtists) -> repository.pagedArtists(query, sort, albumArtists) }
            .cachedIn(scope)

    val genres: Flow<PagingData<app.echo.android.model.library.GenreSummary>> =
        debouncedLibraryQuery
            .flatMapLatest { query -> repository.pagedGenres(query) }
            .cachedIn(scope)

    val composers: Flow<PagingData<app.echo.android.model.library.GenreSummary>> =
        debouncedLibraryQuery
            .flatMapLatest { query -> repository.pagedComposers(query) }
            .cachedIn(scope)

    val folders: Flow<PagingData<FolderSummary>> =
        combine(debouncedLibraryQuery, _folderSortMode) { query, sort -> query to sort }
            .flatMapLatest { (query, sort) -> repository.pagedFolders(query, sort) }
            .cachedIn(scope)

    val localPlaylists: StateFlow<List<EchoPlaylist>> =
        repository.observeLocalPlaylists()
            .stateIn(scope, listSharingStarted, emptyList())

    val favoriteTrackIds: StateFlow<Set<String>> =
        repository.observeFavoriteTrackIds()
            .stateIn(scope, listSharingStarted, emptySet())

    val favoriteAlbums: StateFlow<List<AlbumSummary>> =
        repository.observeLikedAlbums()
            .holdDuringLibraryMutation()
            .stateIn(scope, listSharingStarted, emptyList())

    val likedAlbums: Flow<PagingData<AlbumSummary>> =
        debouncedLibraryQuery.flatMapLatest(repository::pagedLikedAlbums)

    fun observeLikedAlbum(albumKey: String) = repository.observeLikedAlbum(albumKey)

    suspend fun setLikedAlbum(albumKey: String, liked: Boolean) = repository.setLikedAlbum(albumKey, liked)

    suspend fun restoreBuiltinPlaylists() = repository.restoreBuiltinPlaylists()

    val libraryStats: StateFlow<LibraryStats> =
        repository.observeLibraryStats()
            .debounce(400.milliseconds)
            .distinctUntilChanged()
            .stateIn(scope, listSharingStarted, LibraryStats())

    val recommendedTracks: StateFlow<List<EchoTrack>> =
        repository.observeRecommendedTracks()
            .holdDuringLibraryMutation()
            .map { tracks -> tracks.map { it.toEchoTrack() } }
            .stateIn(scope, listSharingStarted, emptyList())

    val recentlyAddedAlbums: StateFlow<List<AlbumSummary>> =
        repository.observeRecentlyAddedAlbums()
            .stateIn(scope, listSharingStarted, emptyList())

    val recentlyPlayedTracks: StateFlow<List<EchoTrack>> =
        repository.observeRecentlyPlayedTracks()
            .map { tracks -> tracks.map { it.toEchoTrack() } }
            .stateIn(scope, listSharingStarted, emptyList())

    private val recommendationSalt = MutableStateFlow(0)
    private var lastRecommendationSalt = 0
    private var lastRecommendedKeys: List<String> = emptyList()
    private val homeAlbumListenStats = repository.observeAlbumListenStats()
        .debounce(400.milliseconds)
        .holdDuringLibraryMutation()
        .stateIn(scope, listSharingStarted, emptyList())
    val rediscoveredAlbums: StateFlow<List<AlbumSummary>> = homeAlbumListenStats
        .map { rows -> rediscoverHomeAlbums(rows, System.currentTimeMillis()) }
        .flowOn(Dispatchers.Default)
        .stateIn(scope, listSharingStarted, emptyList())
    val recommendedAlbums: StateFlow<List<AlbumSummary>> =
        combine(
            homeAlbumListenStats,
            recommendationSalt,
        ) { rows, salt ->
            val keys = LibraryHomeRecommendationPolicy.resolveAlbumKeys(
                seeds = rows.map { it.toListenSeed() },
                nowEpochMs = System.currentTimeMillis(),
                refreshSalt = salt,
                previousSalt = lastRecommendationSalt,
                previousKeys = lastRecommendedKeys,
            )
            lastRecommendationSalt = salt
            lastRecommendedKeys = keys
            val byKey = rows.associateBy { it.albumKey }
            keys.mapNotNull { key -> byKey[key]?.toAlbumSummary() }
        }
            .stateIn(scope, listSharingStarted, emptyList())

    fun refreshHomeRecommendations() {
        recommendationSalt.value += 1
    }

    fun setPlaybackOccupiesStorage(check: () -> Boolean) {
        playbackOccupiesStorage = check
    }

    private var clearingLocalIndex = false
    private val localScanJobs = mutableSetOf<Job>()

    suspend fun cleanupLocalLibrary(): app.echo.android.data.LibraryHygieneResult =
        withContext(Dispatchers.IO) { repository.cleanupLocalLibrary() }

    suspend fun clearLocalLibraryIndex(): Boolean = scope.async {
        if (clearingLocalIndex) return@async false
        clearingLocalIndex = true
        try {
            foregroundWatchJob?.cancelAndJoin()
            clearWatchedFolderRetries()
            pendingAutoWatch = false
            pendingManualScan = null
            pendingMediaStoreRefresh = false
            val scans = localScanJobs.toList()
            scans.forEach { it.cancel() }
            scans.joinAll()
            sampleRateBackfillJob?.cancelAndJoin()
            // Persist before deletion: even an app restart must not silently repopulate the index.
            settingsStore.setLocalLibraryIndexCleared(true)
            repository.clearLocalLibraryIndex()
            _scanState.value = LibraryScanProgress()
            true
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            EchoErrorLog.record(EchoErrorSource.Library, "Failed to clear local library index", throwable = error)
            false
        } finally {
            clearingLocalIndex = false
        }
    }.await()

    private var scanJob: Job? = null
    private var remoteScanJob: Job? = null
    private var sampleRateBackfillJob: Job? = null
    private var foregroundWatchJob: Job? = null
    private var watchedFolderRetryJob: Job? = null
    private val watchedFolderRetries = mutableMapOf<String, Long>()
    private var activeAutoScan: AutomaticScan? = null
    private enum class AutomaticScan { MediaStore, WatchedFolders }
    private var pendingAutoWatch = false
    private var pendingManualScan: (suspend () -> Unit)? = null
    private var pendingMediaStoreRefresh = false
    private var effectivePerformanceMode: EchoEffectivePerformanceMode = EchoEffectivePerformanceMode.Balanced

    val currentQuery: String
        get() = _libraryQuery.value

    fun albumTrackPaging(albumKey: String): Flow<PagingData<EchoTrack>> =
        repository.pagedAlbumTracks(albumKey)
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }

    fun artistAlbumPaging(artistKey: String): Flow<PagingData<AlbumSummary>> =
        repository.pagedArtistAlbums(artistKey)

    fun observeArtistSummary(artistKey: String): Flow<ArtistSummary?> =
        repository.observeArtistSummary(artistKey)

    fun artistTrackPaging(artistKey: String, query: String? = null, sort: LibraryTrackSortMode = LibraryTrackSortMode.Album): Flow<PagingData<EchoTrack>> =
        repository.pagedArtistTracks(artistKey, query, sort)
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }

    fun genreTrackPaging(genreKey: String): Flow<PagingData<EchoTrack>> =
        repository.pagedGenreTracks(genreKey)
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }

    fun composerTrackPaging(composerKey: String): Flow<PagingData<EchoTrack>> =
        repository.pagedComposerTracks(composerKey)
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }

    fun folderTrackPaging(folderKey: String): Flow<PagingData<EchoTrack>> =
        repository.pagedFolderTracks(folderKey)
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }

    fun playlistTrackPaging(playlistId: String): Flow<PagingData<EchoTrack>> =
        repository.pagedPlaylistTracks(playlistId)
            .map { pagingData -> pagingData.map { it.toEchoTrack() } }

    fun updateLibraryQuery(query: String) {
        _libraryQuery.value = query
    }

    fun updateTrackSortMode(sortMode: LibraryTrackSortMode) {
        _trackSortMode.value = sortMode
    }

    fun updateTrackFilter(filter: LibraryTrackFilter) { _trackFilter.value = filter.normalized() }

    suspend fun localTitleIndex(letter: Char): Int = repository.localTitleIndex(letter)

    fun updateAlbumSortMode(sortMode: AlbumSortMode) {
        _albumSortMode.value = sortMode
    }

    fun updateArtistSortMode(sortMode: ArtistSortMode) {
        _artistSortMode.value = sortMode
    }

    fun updateFolderSortMode(sortMode: FolderSortMode) {
        _folderSortMode.value = sortMode
    }

    fun setEffectivePerformanceMode(mode: EchoEffectivePerformanceMode) {
        val previous = effectivePerformanceMode
        if (previous == mode) return
        effectivePerformanceMode = mode
        if (
            LibraryScanPolicy.shouldBackfillMissingSampleRates(
                wasLightweight = previous.isLightweight,
                isLightweight = mode.isLightweight,
            )
        ) {
            startMissingSampleRateBackfill()
        }
    }

    fun refreshLibrary() {
        refreshLibrary(relativePathPrefix = null)
    }

    fun startWatchingMediaStore(resolver: ContentResolver) {
        if (mediaStoreObserver != null) return
        mediaStoreObserver = app.echo.android.data.MediaStoreLibraryObserver(
            resolver = resolver,
            scope = scope,
            onChanged = {
                when {
                    clearingLocalIndex -> Unit
                    else -> {
                        pendingMediaStoreRefresh = true
                        drainPendingScans()
                        onWatchedFolderChanged()
                    }
                }
            },
        ).also { it.start() }
        refreshLibraryIfEmpty()
    }

    fun onPlaybackStorageIdle() {
        drainPendingScans()
    }

    fun onPlaybackStorageBusy() {
        sampleRateBackfillJob?.cancel()
        val source = activeAutoScan ?: return
        val job = scanJob?.takeIf { it.isActive } ?: return
        deferAutomaticScan(source)
        job.cancel()
    }

    fun onForeground() {
        libraryForeground = true
        if (folderChangeObserverJob == null) {
            folderChangeObserverJob = scope.launch {
                settingsStore.observedLibraryTreeUris
                    .flatMapLatest { uris ->
                        if (uris.isEmpty()) emptyFlow() else observeDocumentTreeChanges(resolver, uris)
                    }
                    .collect { onWatchedFolderChanged() }
            }
        }
        drainPendingScans()
        scheduleWatchedFolderCheck()
    }

    fun onBackground() {
        libraryForeground = false
        folderChangeObserverJob?.cancel()
        folderChangeObserverJob = null
        clearPendingFolderCheck()
        watchedFolderRetryJob?.cancel()
        if (activeAutoScan == AutomaticScan.WatchedFolders) scanJob?.cancel()
    }

    private fun onWatchedFolderChanged() {
        if (!libraryForeground) return
        watchedFolderChangePending = true
        scheduleWatchedFolderCheck()
    }

    private fun scheduleWatchedFolderCheck(waitMs: Long = LibraryFolderWatchPolicy.ForegroundDebounceMs) {
        foregroundWatchJob?.cancel()
        foregroundWatchJob = scope.launch {
            delay(waitMs)
            if (!settingsStore.watchedFolderRescanEnabled()) return@launch
            refreshWatchedTreesIfDue()
        }
    }

    fun cancelWatchedFolderRescan() {
        clearPendingFolderCheck()
        clearWatchedFolderRetries()
        if (activeAutoScan == AutomaticScan.WatchedFolders) scanJob?.cancel()
    }

    private fun clearPendingFolderCheck() {
        foregroundWatchJob?.cancel()
        pendingAutoWatch = false
        watchedFolderChangePending = false
    }

    fun refreshLibraryIfEmpty() {
        if (clearingLocalIndex || scanJob?.isActive == true) return
        scope.launch {
            val localMediaStoreCount = withContext(Dispatchers.IO) {
                repository.countTracksFromSource(LibrarySource.MediaStore.id)
            }
            if (!LibraryScanPolicy.shouldRefreshLocalLibraryAfterPermissionGrant(localMediaStoreCount)) {
                return@launch
            }
            refreshLibrary(relativePathPrefix = null, auto = true)
        }
    }

    suspend fun saveLibraryFolderScanRules(treeUri: Uri, rules: LibraryFolderScanRules) {
        val documentId = requireNotNull(MediaStoreAudioFolder.fromTreeUri(treeUri)?.documentId)
        settingsStore.rememberWatchedLibraryTree(treeUri.toString(), documentId, rules)
    }

    fun refreshLibraryFolder(treeUri: Uri, forceMetadataRead: Boolean = false) {
        val folder = MediaStoreAudioFolder.fromTreeUri(treeUri)
        if (folder == null) {
            val message = "Unsupported folder source. Please choose a local music folder or scan all audio."
            _scanState.value = LibraryScanProgress(
                phase = LibraryScanPhase.Error,
                error = message,
                isCompleted = true,
            )
            EchoErrorLog.record(EchoErrorSource.Library, message)
            return
        }
        if (folder.treeUri == null) {
            refreshLibrary(relativePathPrefix = folder.relativePathPrefix)
        } else {
            startScanJob {
                scanRegisteredFolder(treeUri, folder, forceMetadataRead = forceMetadataRead)
            }
        }
    }

    fun refreshReceivedMusicFolder(treeUri: Uri) {
        val folder = MediaStoreAudioFolder.fromTreeUri(treeUri) ?: return
        // SAF has the completed files immediately, before MediaStore indexing catches up.
        startScanJob {
            scanRegisteredFolder(treeUri, folder.copy(treeUri = treeUri), freshListing = true)
        }
    }

    private fun refreshLibrary(relativePathPrefix: String?, auto: Boolean = false) {
        startScanJob(automatic = AutomaticScan.MediaStore.takeIf { auto }) {
            try {
                val managedFolders = settingsStore.watchedLibraryTrees()
                val savedOptions = settingsStore.libraryScanOptions()
                val effectiveOptions = if (auto) savedOptions.skipManagedFolders(managedFolders)
                    else savedOptions.withFolderIgnoredPaths(managedFolders)
                repository.refreshMediaStoreSnapshot(
                    relativePathPrefix = relativePathPrefix,
                    skipSampleRateRead = skipSampleRateRead(),
                    options = effectiveOptions,
                    removeExcludedFromLibrary = !auto,
                ).collect { progress ->
                    val localProgress = if (auto) progress.copy(isAutomatic = true) else progress
                    publishScanProgress(_scanState, localProgress, "Library scan failed")
                }
            } catch (error: CancellationException) {
                _scanState.value = _scanState.value.copy(
                    phase = LibraryScanPhase.Cancelled,
                    currentTitle = null,
                    error = null,
                    isCompleted = true,
                    isAutomatic = auto,
                )
                throw error
            } catch (error: Throwable) {
                publishScanFailure(_scanState, error.message ?: "Library scan failed", error, isAutomatic = auto)
            }
        }
    }

    private fun deferAutomaticScan(source: AutomaticScan) {
        when (source) {
            AutomaticScan.MediaStore -> pendingMediaStoreRefresh = true
            AutomaticScan.WatchedFolders -> pendingAutoWatch = true
        }
    }

    private fun startScanJob(automatic: AutomaticScan? = null, block: suspend () -> Unit) {
        if (clearingLocalIndex) return
        if (automatic != null && playbackOccupiesStorage()) {
            deferAutomaticScan(automatic)
            return
        }
        val current = scanJob
        if (current != null && !current.isCompleted) {
            if (automatic != null) {
                deferAutomaticScan(automatic)
                return
            }
            // Finish an in-flight manual scan before starting the latest requested one.
            pendingManualScan = block
            if (activeAutoScan != null && current.isActive) {
                deferAutomaticScan(checkNotNull(activeAutoScan))
                current.cancel()
            }
            return
        }
        val job = scope.launch(start = CoroutineStart.LAZY) {
            if (automatic != null && settingsStore.localLibraryIndexCleared()) return@launch
            if (automatic == null) settingsStore.setLocalLibraryIndexCleared(false)
            block()
        }
        scanJob = job
        activeAutoScan = automatic
        localScanJobs += job
        job.invokeOnCompletion {
            scope.launch {
                localScanJobs -= job
                if (scanJob === job) {
                    scanJob = null
                    activeAutoScan = null
                }
                drainPendingScans()
            }
        }
        job.start()
    }

    private fun drainPendingScans() {
        if (clearingLocalIndex || scanJob?.isCompleted == false) return
        val manual = pendingManualScan
        if (manual != null) {
            pendingManualScan = null
            startScanJob(block = manual)
            return
        }
        if (pendingAutoWatch && libraryForeground && !playbackOccupiesStorage()) {
            pendingAutoWatch = false
            refreshWatchedTreesIfDue()
            return
        }
        if (pendingMediaStoreRefresh && !playbackOccupiesStorage()) {
            pendingMediaStoreRefresh = false
            refreshLibrary(relativePathPrefix = null, auto = true)
        }
    }

    private suspend fun scanRegisteredFolder(
        treeUri: Uri,
        folder: MediaStoreAudioFolder,
        freshListing: Boolean = false,
        forceMetadataRead: Boolean = false,
    ) {
        try {
            val documentId = folder.documentId ?: return
            val uri = treeUri.toString()
            settingsStore.rememberWatchedLibraryTree(uri, documentId)
            val folders = settingsStore.watchedLibraryTrees()
            val normalizedId = LibraryFolderWatchPolicy.normalizeDocumentId(documentId)
            val configured = folders.firstOrNull { it.uri == uri || it.documentId == normalizedId }
            val options = settingsStore.libraryScanOptions().withFolderIgnoredPaths(folders)
            val succeeded = scanDocumentTree(folder, options, configured?.rules ?: LibraryFolderScanRules(),
                quiet = false, freshListing = freshListing, forceMetadataRead = forceMetadataRead)
            configured?.let {
                watchedFolderRetries.remove(it.uri)
                settingsStore.markWatchedLibraryTreeScanned(it.uri, System.currentTimeMillis(), succeeded)
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            publishScanFailure(_scanState, error.message ?: "Could not save music folder", error)
        }
    }

    private fun refreshWatchedTreesIfDue() {
        if (!libraryForeground) return
        if (playbackOccupiesStorage()) {
            pendingAutoWatch = true
            return
        }
        startScanJob(automatic = AutomaticScan.WatchedFolders) {
            if (!settingsStore.watchedFolderRescanEnabled()) return@startScanJob
            val granted = resolver.persistedUriPermissions
                .filter { it.isReadPermission }
                .map { it.uri.toString() }
                .toSet()
            val pruned = withContext(Dispatchers.IO) { settingsStore.pruneWatchedLibraryTrees(granted) }
            val now = System.currentTimeMillis()
            watchedFolderRetries.keys.retainAll(pruned.filter { it.rules.watch }.map { it.uri }.toSet())
            val retryUris = watchedFolderRetries.filterValues { it <= now }.keys
            if (watchedFolderChangePending) {
                val mostRecent = pruned.filter { it.rules.watch }.maxOfOrNull { it.lastScanAttemptEpochMs } ?: 0L
                val wait = LibraryFolderWatchPolicy.autoRescanMinIntervalMs(effectivePerformanceMode.isLightweight) -
                    (now - mostRecent).coerceAtLeast(0)
                if (wait > 0 && retryUris.isEmpty() && libraryForeground) {
                    scheduleWatchedFolderCheck(wait)
                    return@startScanJob
                }
                watchedFolderChangePending = false
            }
            val due = pruned.filter { it.uri in retryUris } + LibraryFolderWatchPolicy.treesDueForAutoScan(
                trees = pruned,
                nowEpochMs = now,
                storageBusy = playbackOccupiesStorage(),
                lightweight = effectivePerformanceMode.isLightweight,
                enabled = true,
            ).filterNot { it.uri in watchedFolderRetries }
            if (due.isEmpty()) {
                scheduleWatchedFolderRetry()
                return@startScanJob
            }
            val globalOptions = settingsStore.libraryScanOptions().withFolderIgnoredPaths(pruned)
            for (tree in due) {
                if (!libraryForeground) break
                if (playbackOccupiesStorage()) {
                    pendingAutoWatch = true
                    break
                }
                val current = settingsStore.watchedLibraryTrees().firstOrNull { it.uri == tree.uri && it.rules.watch } ?: continue
                val uri = runCatching { Uri.parse(tree.uri) }.getOrNull() ?: continue
                val folder = MediaStoreAudioFolder.fromTreeUri(uri) ?: continue
                if (folder.treeUri == null) continue
                val managedChildren = pruned.filter {
                    it.uri != tree.uri && LibraryFolderWatchPolicy.documentIdCovers(tree.documentId, it.documentId)
                }
                val succeeded = scanDocumentTree(
                    folder, globalOptions.skipManagedFolders(managedChildren), current.rules, quiet = true,
                )
                val attemptedAt = System.currentTimeMillis()
                settingsStore.markWatchedLibraryTreeScanned(tree.uri, attemptedAt, succeeded)
                if (tree.uri in retryUris || succeeded) watchedFolderRetries.remove(tree.uri)
                else watchedFolderRetries[tree.uri] = attemptedAt + LibraryFolderWatchPolicy.FailedScanRetryDelayMs
            }
            scheduleWatchedFolderRetry()
        }
    }

    private fun scheduleWatchedFolderRetry() {
        watchedFolderRetryJob?.cancel()
        val next = watchedFolderRetries.values.minOrNull() ?: return
        if (!libraryForeground || playbackOccupiesStorage()) return
        watchedFolderRetryJob = scope.launch {
            delay((next - System.currentTimeMillis()).coerceAtLeast(0L))
            refreshWatchedTreesIfDue()
        }
    }

    private fun clearWatchedFolderRetries() {
        watchedFolderRetryJob?.cancel()
        watchedFolderRetries.clear()
    }

    private suspend fun scanDocumentTree(
        folder: MediaStoreAudioFolder,
        options: LibraryScanOptions,
        rules: LibraryFolderScanRules,
        quiet: Boolean,
        freshListing: Boolean = false,
        forceMetadataRead: Boolean = false,
    ): Boolean {
        val treeUri = folder.treeUri ?: return false
        var completed = false
        try {
            repository.refreshDocumentTreeSnapshot(
                treeUri = treeUri,
                relativePathPrefix = folder.relativePathPrefix,
                skipSampleRateRead = skipSampleRateRead(),
                options = options,
                removeExcludedFromLibrary = !quiet,
                reuseDirectoryListings = !freshListing && LibraryFolderWatchPolicy.shouldReuseCachedDirectoryListing(),
                forceMetadataRead = forceMetadataRead,
            ).collect { snapshot ->
                val listingCompleted = snapshot.phase == LibraryScanPhase.Completed
                completed = listingCompleted && snapshot.error == null
                val progress = if (listingCompleted && (rules.importITunes || rules.importOtherPlaylists)) {
                    val (imported, partial) = try {
                        scannedPlaylists().importNew(treeUri.toString(), options, rules)
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (error: Exception) {
                        EchoErrorLog.record(EchoErrorSource.Library, "Playlist import failed", throwable = error)
                        0 to true
                    }
                    snapshot.copy(importedPlaylistCount = imported, playlistImportPartial = partial)
                } else snapshot
                if (!quiet) {
                    publishScanProgress(_scanState, progress, "Document tree scan failed")
                } else if (
                    progress.isCompleted &&
                    (progress.importedPlaylistCount > 0 || LibraryFolderWatchPolicy.scanMadeLibraryChanges(
                        inserted = progress.insertedCount,
                        updated = progress.updatedCount,
                        deleted = progress.deletedCount,
                    ))
                ) {
                    publishScanProgress(_scanState, progress.copy(isAutomatic = true), "Document tree scan failed")
                } else if (progress.phase == LibraryScanPhase.Error) {
                    EchoErrorLog.record(
                        EchoErrorSource.Library,
                        progress.error ?: "Document tree scan failed",
                    )
                }
            }
            return completed
        } catch (error: CancellationException) {
            if (!quiet) {
                _scanState.value = _scanState.value.copy(
                    phase = LibraryScanPhase.Cancelled,
                    currentTitle = null,
                    error = null,
                    isCompleted = true,
                    isAutomatic = false,
                )
            }
            throw error
        } catch (error: Throwable) {
            if (quiet) {
                EchoErrorLog.record(
                    EchoErrorSource.Library,
                    error.message ?: "Document tree scan failed",
                    throwable = error,
                )
            } else {
                publishScanFailure(_scanState, error.message ?: "Document tree scan failed", error)
            }
            return false
        }
    }

    fun cancelScan() {
        pendingMediaStoreRefresh = false
        foregroundWatchJob?.cancel()
        clearWatchedFolderRetries()
        pendingAutoWatch = false
        pendingManualScan = null
        val job = scanJob
        if (job?.isActive == true) {
            val isAutomatic = activeAutoScan != null
            job.cancel()
            _scanState.value = _scanState.value.copy(
                phase = LibraryScanPhase.Cancelled,
                currentTitle = null,
                error = null,
                isCompleted = true,
                isAutomatic = isAutomatic,
            )
        }
    }

    fun refreshSubsonic(
        endpoint: SubsonicEndpoint,
        onResolved: (suspend (SubsonicEndpoint) -> Unit)? = null,
        onSucceeded: ((SubsonicEndpoint) -> Unit)? = null,
    ) {
        val used = AtomicReference(endpoint)
        startRemoteSync(
            fallbackError = appContext.getString(R.string.remote_sync_subsonic_failed),
            onSucceeded = { onSucceeded?.invoke(used.get()) },
        ) {
            repository.refreshSubsonicSnapshot(endpoint, onResolved = { used.set(it); onResolved?.invoke(it) })
        }
    }

    fun deleteRemoteSource(source: String) {
        scope.launch(Dispatchers.IO) {
            repository.deleteRemoteLibrarySource(source)
        }
    }

    fun refreshWebDav(endpoint: WebDavEndpoint) {
        startRemoteSync(
            fallbackError = appContext.getString(R.string.remote_sync_webdav_failed),
        ) {
            repository.refreshWebDavSnapshot(endpoint)
        }
    }

    fun refreshSmb(endpoint: app.echo.android.smb.EchoSmbEndpoint) {
        startRemoteSync(
            fallbackError = appContext.getString(R.string.remote_sync_smb_failed),
        ) {
            repository.refreshSmbSnapshot(endpoint)
        }
    }

    fun refreshOneDrive(library: app.echo.android.data.OneDriveLibrary, folder: app.echo.android.data.OneDriveFolder) {
        startRemoteSync(fallbackError = appContext.getString(R.string.remote_sync_onedrive_failed)) {
            library.sync(folder)
        }
    }

    fun refreshMountedSshfs(tree: Uri) {
        val treeKey = java.util.UUID.nameUUIDFromBytes(tree.toString().toByteArray(Charsets.UTF_8))
        startRemoteSync(fallbackError = appContext.getString(R.string.remote_sync_sshfs_failed)) {
            repository.refreshDocumentTreeSnapshot(
                treeUri = tree,
                relativePathPrefix = "SSHFS/$treeKey/",
                options = LibraryScanOptions(0L, 0L, false, true),
            )
        }
    }

    fun refreshJellyfin(
        endpoint: JellyfinEndpoint,
        onSucceeded: ((accessToken: String, userId: String) -> Unit)? = null,
    ) {
        var accessToken: String? = null
        var userId: String? = null
        startRemoteSync(
            fallbackError = appContext.getString(R.string.remote_sync_jellyfin_failed),
            onSucceeded = {
                val token = accessToken
                val id = userId
                if (!token.isNullOrBlank() && !id.isNullOrBlank()) {
                    onSucceeded?.invoke(token, id)
                }
            },
        ) {
            repository.refreshJellyfinSnapshot(endpoint) { token, id ->
                accessToken = token
                userId = id
            }
        }
    }

    suspend fun authenticateJellyfin(endpoint: JellyfinEndpoint): JellyfinEndpoint =
        withContext(Dispatchers.IO) {
            repository.authenticateJellyfin(endpoint)
        }

    suspend fun importM3uPlaylist(name: String, text: String): EchoPlaylist? =
        withContext(Dispatchers.IO) {
            repository.importM3uPlaylist(name, text)
        }

    suspend fun exportM3uPlaylist(playlistId: String): String? =
        withContext(Dispatchers.IO) {
            repository.exportM3uPlaylist(playlistId)
        }

    private fun startRemoteSync(
        fallbackError: String,
        onSucceeded: (() -> Unit)? = null,
        progressFlow: () -> Flow<LibraryScanProgress>,
    ) {
        if (remoteScanJob?.isActive == true) {
            _remoteScanState.value = _remoteScanState.value.copy(
                currentTitle = appContext.getString(R.string.remote_sync_already_running),
                error = appContext.getString(R.string.remote_sync_already_running),
            )
            return
        }
        _remoteScanState.value = LibraryScanProgress(phase = LibraryScanPhase.Preparing)
        remoteScanJob = scope.launch {
            try {
                progressFlow().collect { progress ->
                    publishScanProgress(_remoteScanState, progress, fallbackError)
                    if (progress.phase == LibraryScanPhase.Completed && progress.isCompleted) {
                        onSucceeded?.invoke()
                    }
                }
            } catch (error: CancellationException) {
                _remoteScanState.value = _remoteScanState.value.copy(
                    phase = LibraryScanPhase.Cancelled,
                    currentTitle = null,
                    error = null,
                    isCompleted = true,
                )
                throw error
            } catch (error: Throwable) {
                publishScanFailure(_remoteScanState, error.message ?: fallbackError, error)
            }
        }
    }

    fun cancelRemoteScan() {
        val job = remoteScanJob
        if (job?.isActive == true) {
            job.cancel()
            _remoteScanState.value = _remoteScanState.value.copy(
                phase = LibraryScanPhase.Cancelled,
                currentTitle = null,
                error = null,
                isCompleted = true,
            )
        }
    }

    fun songQuerySnapshot(): LibrarySongQuery = LibrarySongQuery(currentQuery, _trackSortMode.value, _trackFilter.value)

    suspend fun queueAroundTrack(
        trackId: String,
        selectedLibrarySource: String,
        query: LibrarySongQuery = songQuerySnapshot(),
    ): app.echo.android.data.LibrarySongQueuePage =
        repository.queueAroundTrack(
            query = query.text,
            anchorTrackId = trackId,
            selectedLibrarySource = selectedLibrarySource,
            sort = query.sort,
            filter = query.filter,
        )

    fun artistNavigationTarget(name: String, artworkUri: String? = null): ArtistSummary? =
        app.echo.android.data.artistNavigationTarget(name, artworkUri)

    suspend fun contributingArtists(trackId: String, name: String, artworkUri: String?): List<ArtistSummary> =
        repository.contributingArtists(trackId, name, artworkUri)

    suspend fun albumSummaryForTrack(trackId: String): AlbumSummary? =
        withContext(Dispatchers.IO) {
            repository.albumSummaryForTrack(trackId)
        }

    suspend fun artistSummaryForTrack(trackId: String): ArtistSummary? =
        withContext(Dispatchers.IO) {
            repository.artistSummaryForTrack(trackId)
        }

    suspend fun collectionTracksForPlayback(origin: app.echo.android.model.library.LibraryPlaybackOrigin, anchorId: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.collectionTracksForPlayback(origin, anchorId).map { it.toEchoTrack() }
        }

    suspend fun albumTracksForPlayback(albumKey: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.albumTracksForPlayback(albumKey).map { it.toEchoTrack() }
        }

    suspend fun artistTracksForPlayback(artistKey: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.artistTracksForPlayback(artistKey).map { it.toEchoTrack() }
        }

    suspend fun genreTracksForPlayback(genreKey: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.genreTracksForPlayback(genreKey).map { it.toEchoTrack() }
        }

    suspend fun composerTracksForPlayback(composerKey: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.composerTracksForPlayback(composerKey).map { it.toEchoTrack() }
        }

    suspend fun folderTracksForPlayback(folderKey: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.folderTracksForPlayback(folderKey).map { it.toEchoTrack() }
        }

    suspend fun playlistTracksForPlayback(playlistId: String): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.playlistTracksForPlayback(playlistId).map { it.toEchoTrack() }
        }

    suspend fun trackById(trackId: String): EchoTrack? =
        withContext(Dispatchers.IO) {
            repository.trackById(trackId)?.toEchoTrack()
        }

    suspend fun matchSetlist(setlist: app.echo.android.model.library.ArtistSetlist) =
        withContext(Dispatchers.IO) {
            repository.matchSetlist(setlist)
        }

    suspend fun tracksByIds(ids: List<String>): List<EchoTrack> =
        withContext(Dispatchers.IO) {
            repository.tracksByIds(ids)
        }

    suspend fun readEmbeddedLyrics(trackId: String): String? =
        withContext(Dispatchers.IO) {
            repository.readEmbeddedLyrics(trackId)
        }

    suspend fun toggleFavorite(trackId: String): Boolean =
        withContext(Dispatchers.IO) {
            repository.toggleFavorite(trackId)
        }

    suspend fun exportBackupPlaylists() =
        withContext(Dispatchers.IO) {
            repository.exportBackupPlaylists()
        }

    suspend fun exportBackupFavorites() =
        withContext(Dispatchers.IO) {
            repository.exportBackupFavorites()
        }

    suspend fun restoreBackupCatalog(
        playlists: List<app.echo.android.model.backup.EchoBackupPlaylist>,
        favorites: List<app.echo.android.model.backup.EchoBackupTrackRef>,
    ) = withContext(Dispatchers.IO) {
        repository.restoreBackupCatalog(playlists, favorites)
    }

    suspend fun createLocalPlaylist(name: String): EchoPlaylist? =
        withContext(Dispatchers.IO) {
            repository.createLocalPlaylist(name)
        }

    suspend fun renameLocalPlaylist(playlistId: String, name: String): Boolean =
        withContext(Dispatchers.IO) {
            repository.renameLocalPlaylist(playlistId, name)
        }

    suspend fun deleteLocalPlaylist(playlistId: String): Boolean =
        withContext(Dispatchers.IO) {
            repository.deleteLocalPlaylist(playlistId)
        }

    suspend fun addTrackToLocalPlaylist(playlistId: String, trackId: String): Boolean =
        withContext(Dispatchers.IO) {
            repository.addTrackToLocalPlaylist(playlistId, trackId)
        }

    suspend fun removeTrackFromLocalPlaylist(playlistId: String, trackId: String): Boolean =
        withContext(Dispatchers.IO) {
            repository.removeTrackFromLocalPlaylist(playlistId, trackId)
        }

    suspend fun reorderLocalPlaylistTracks(
        playlistId: String,
        fromIndex: Int,
        toIndex: Int,
    ): Boolean =
        withContext(Dispatchers.IO) {
            repository.reorderLocalPlaylistTracks(playlistId, fromIndex, toIndex)
        }

    suspend fun reorderAlbumTracks(
        albumKey: String,
        fromIndex: Int,
        toIndex: Int,
    ): Boolean =
        withContext(Dispatchers.IO) {
            repository.reorderAlbumTracks(albumKey, fromIndex, toIndex)
        }

    suspend fun searchLocalLibrary(query: String): LocalLibrarySearchResults =
        withContext(Dispatchers.IO) {
            repository.searchLocalLibrary(query)
        }

    suspend fun writeReplayGainTrackGain(trackId: String, gainDb: Float) =
        withContext(Dispatchers.IO) {
            repository.writeReplayGainTrackGain(trackId, gainDb)
        }

    suspend fun updateTrackMetadata(update: EchoTrackMetadataUpdate): TrackMetadataUpdateResult =
        withContext(Dispatchers.IO) {
            repository.updateTrackMetadata(update)
        }

    suspend fun writeEmbeddedTagsForTrack(
        trackId: String,
        lyricsText: String? = null,
        artworkUri: String? = null,
        composerModified: Boolean = false,
        genreModified: Boolean = false,
    ): EmbeddedTagWriteResult =
        withContext(Dispatchers.IO) {
            repository.writeEmbeddedTagsForTrack(trackId, lyricsText, artworkUri, composerModified, genreModified)
        }

    suspend fun updateTrackArtwork(trackId: String, artworkUri: Uri): TrackMetadataUpdateResult =
        withContext(Dispatchers.IO) {
            repository.updateTrackArtwork(trackId, artworkUri.toString())
        }

    suspend fun writeEmbeddedLyrics(trackId: String, lyricsText: String): TrackMetadataUpdateResult =
        withContext(Dispatchers.IO) {
            repository.writeEmbeddedLyrics(trackId, lyricsText)
        }

    fun clear() {
        mediaStoreObserver?.stop()
        mediaStoreObserver = null
        onBackground()
        pendingMediaStoreRefresh = false
        scanJob?.cancel()
        remoteScanJob?.cancel()
        sampleRateBackfillJob?.cancel()
    }

    private fun startMissingSampleRateBackfill() {
        if (clearingLocalIndex) return
        if (scanJob?.isActive == true) return
        if (sampleRateBackfillJob?.isActive == true) return
        if (playbackOccupiesStorage()) return
        sampleRateBackfillJob = scope.launch {
            runCatching { repository.backfillMissingSampleRates() }
        }
    }

    private fun skipSampleRateRead(): Boolean =
        LibraryScanPolicy.shouldSkipSampleRateRead(
            lightweight = effectivePerformanceMode.isLightweight,
            storageBusy = playbackOccupiesStorage(),
        )

    private fun <T> Flow<T>.holdDuringLibraryMutation(): Flow<T> =
        libraryMutationInProgress.flatMapLatest { mutating ->
            if (mutating) {
                flow { awaitCancellation() }
            } else {
                this@holdDuringLibraryMutation
            }
        }

    private fun publishScanProgress(
        target: MutableStateFlow<LibraryScanProgress>,
        progress: LibraryScanProgress,
        fallback: String,
    ) {
        target.value = progress
        if (progress.phase == LibraryScanPhase.Error) {
            EchoErrorLog.record(EchoErrorSource.Library, progress.error ?: fallback)
        }
    }

    private fun publishScanFailure(
        target: MutableStateFlow<LibraryScanProgress>,
        message: String,
        error: Throwable,
        isAutomatic: Boolean = false,
    ) {
        target.value = target.value.copy(
            phase = LibraryScanPhase.Error,
            currentTitle = null,
            error = message,
            isCompleted = true,
            isAutomatic = isAutomatic,
        )
        EchoErrorLog.record(EchoErrorSource.Library, message, throwable = error)
    }
}
