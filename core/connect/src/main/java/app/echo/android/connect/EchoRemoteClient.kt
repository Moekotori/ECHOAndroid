package app.echo.android.connect

import android.content.Context
import androidx.annotation.StringRes
import app.echo.android.model.connect.EchoRemoteAlbum
import app.echo.android.model.connect.EchoLinkPhonePresenceTrack
import app.echo.android.model.connect.EchoRemoteCommand
import app.echo.android.model.connect.EchoRemoteConnectionState
import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.connect.EchoLinkLibraryQueryPolicy
import app.echo.android.model.connect.EchoRemoteLibraryState
import app.echo.android.model.connect.EchoRemoteLyrics
import app.echo.android.model.connect.EchoRemoteMessage
import app.echo.android.model.connect.EchoRemotePlaybackSnapshot
import app.echo.android.model.connect.EchoRemotePlaylist
import app.echo.android.model.connect.EchoRemoteStatus
import app.echo.android.model.connect.EchoRemoteStreamItem
import app.echo.android.model.connect.EchoRemoteTrack
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.library.LibrarySource
import app.echo.android.model.playback.EchoLinkPlaybackUri
import app.echo.android.model.settings.EchoLibraryCategory
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class EchoRemoteClient internal constructor(
    private val scope: CoroutineScope,
    private val transport: EchoLinkTransport = OkHttpEchoLinkTransport(),
    private val connectRetryDelayMs: Long = 500L,
    private val statusPollIntervalMs: Long = StatusPollIntervalMs,
    private val appContext: Context? = null,
    private val eventRetryDelayMs: Long = 1_000L,
    private val backgroundStatusPollIntervalMs: Long = 30_000L,
) {
    constructor(scope: CoroutineScope) : this(scope, OkHttpEchoLinkTransport())
    constructor(scope: CoroutineScope, context: Context) : this(scope, OkHttpEchoLinkTransport(), appContext = context)

    private fun text(@StringRes id: Int, vararg args: Any): String {
        val ctx = appContext ?: return "error"
        return if (args.isEmpty()) ctx.getString(id) else ctx.getString(id, *args)
    }

    private val _status = MutableStateFlow(EchoRemoteStatus())
    val status: StateFlow<EchoRemoteStatus> = _status.asStateFlow()

    private val noticeGate = EchoConnectionNoticeGate()
    private val _notices = kotlinx.coroutines.flow.MutableSharedFlow<String>(extraBufferCapacity = 8,
        onBufferOverflow = kotlinx.coroutines.channels.BufferOverflow.DROP_OLDEST)
    val notices: kotlinx.coroutines.flow.SharedFlow<String> = _notices
    private fun notice(key: String, message: String) {
        if (noticeGate.accept(key)) _notices.tryEmit(message)
    }
    private val remoteCommandMutex = kotlinx.coroutines.sync.Mutex()
    private val controls: EchoRemoteControlSession by lazy {
        EchoRemoteControlSession(scope, transport, { target, response ->
            statusRefreshGeneration += 1
            applyStatus(target, response)
        }, ::publishControls,
            onFailure = { target, error ->
                if (!rejectAuthentication(target, error)) {
                    val code = (error as? EchoLinkHttpException)?.statusCode
                    if (code != null && code in 400..499 || code == 501) {
                        val message = error.userMessage()
                        lastCommandError = message
                        _status.update { it.copy(error = message) }
                        notice("control-http:$code", message)
                    } else markReconnecting(target, error)
                }
            }, onNotice = { reason ->
                val message = text(when (reason) {
                    "queued" -> R.string.remote_control_queued
                    "uncertain" -> R.string.remote_control_uncertain
                    "unsupported" -> R.string.remote_control_unsupported
                    else -> R.string.remote_control_expired
                })
                notice("control:$reason", message)
                if (reason != "queued") _status.update { it.copy(error = message) }
            }, commandMutex = remoteCommandMutex)
    }
    private fun publishControls() {
        _status.update { it.copy(playback = controls.projected(), controlPending = controls.pending) }
    }

    private val _library = MutableStateFlow(EchoRemoteLibraryState())
    val library: StateFlow<EchoRemoteLibraryState> = _library.asStateFlow()
    private val playlistArtwork = EchoLinkPlaylistArtwork(transport)
    private val bridgeFolders = EchoBridgeFolderBrowser(scope, transport, { endpoint }, _library) { it.userMessage() }
    private val queueBrowser = EchoLinkRemoteQueue(scope, transport, { endpoint },
        { _status.value.playback.queue }, { it.userMessage() })
    val remoteQueue = queueBrowser.state
    fun isPhoneLibraryUnsupported(error: Throwable): Boolean =
        (error as? EchoLinkHttpException)?.statusCode in listOf(404, 405, 501)

    fun phoneLibraryFailureStatus(error: Throwable): String = when {
        isPhoneLibraryUnsupported(error) -> "unsupported"
        (error as? EchoLinkHttpException)?.statusCode in listOf(401, 403) -> "auth_error"
        error is java.io.IOException && error !is EchoLinkHttpException -> "network_error"
        else -> "error"
    }

    suspend fun registerPhoneLibrary(target: EchoRemoteEndpoint,
        registration: app.echo.android.model.connect.EchoPhoneLibraryRegistration) = transport.registerPhoneLibrary(target, registration)

    suspend fun unregisterPhoneLibrary(target: EchoRemoteEndpoint, sessionId: String) =
        transport.unregisterPhoneLibrary(target, sessionId)

    suspend fun updatePhonePresence(target: EchoRemoteEndpoint, track: EchoLinkPhonePresenceTrack?) =
        transport.updatePhonePresence(target, track)

    fun refreshQueue() { queueBrowser.startWatching(); queueBrowser.refresh() }
    fun loadMoreQueue() = queueBrowser.loadMore()
    fun loadPreviousQueue() = queueBrowser.loadPrevious()
    fun cancelQueueRequests() = queueBrowser.stopWatching()
    fun setQueueVisibleAnchor(index: Int) = queueBrowser.setVisibleAnchor(index)
    fun moveQueueItem(queueId: String, toIndex: Int) = queueBrowser.move(queueId, toIndex)
    fun removeQueueItem(queueId: String) {
        val target = endpoint ?: return
        if (!remoteQueue.value.supportsRemovingItems || _status.value.connectionState != EchoRemoteConnectionState.Connected) return
        val connection = connectGeneration
        scope.launch {
            dispatchCommand(target, EchoRemoteCommand.RemoveQueueItem(queueId),
                onSuccess = queueBrowser::refreshAfterMutation,
                onFailure = { if ((it as? EchoLinkHttpException)?.statusCode == 409) queueBrowser.refreshAfterMutation() },
                connection = connection)
        }
    }
    fun confirmQueueSelection(queueId: String) {
        controls.clear()
        if (_status.value.connectionState != EchoRemoteConnectionState.Connected) {
            notice("relative:offline", text(R.string.remote_control_relative_offline)); return
        }
        queueBrowser.confirmSelection(queueId)
    }

    private var refreshOnForeground = false
    private var foreground = true
    private var backgroundPhoneLibraryRequired = false
    private var backgroundPhonePresenceRequired = false
    private val backgroundConnectionRequired: Boolean
        get() = backgroundPhoneLibraryRequired || backgroundPhonePresenceRequired
    private var pollFailures = 0
    private var authRejected = false

    /** An explicitly enabled phone share owns low-frequency background connection checks. */
    fun setBackgroundConnectionRequired(required: Boolean) {
        val wasRequired = backgroundConnectionRequired
        backgroundPhoneLibraryRequired = required
        updateBackgroundConnection(wasRequired)
    }

    fun setPhonePresenceBackgroundConnectionRequired(required: Boolean) {
        val wasRequired = backgroundConnectionRequired
        backgroundPhonePresenceRequired = required
        updateBackgroundConnection(wasRequired)
    }

    private fun updateBackgroundConnection(wasRequired: Boolean) {
        val required = backgroundConnectionRequired
        if (wasRequired == required) return
        if (foreground) return
        if (!required) {
            statusPollJob?.cancel()
            foregroundRefreshJob?.cancel()
            statusRefreshGeneration += 1
        } else if (endpoint != null && !authRejected && connectJob?.isActive != true) {
            startRealtimeStatus()
        }
    }

    fun setForeground(visible: Boolean) {
        if (foreground == visible) return
        foreground = visible
        controls.setActive(visible)
        if (!visible) {
            stopEventStream()
            statusPollJob?.cancel()
            foregroundRefreshJob?.cancel()
            statusRefreshGeneration += 1
            if (libraryRefreshJob?.isActive == true || collectionLoadActive()) {
                refreshOnForeground = true
                libraryRefreshJob?.cancel()
                cancelCollectionLoads()
                _library.update { it.copy(isLoading = false, isLoadingMore = false) }
            }
            if (backgroundConnectionRequired && connectJob?.isActive != true) startRealtimeStatus()
        } else if (endpoint != null && !authRejected) {
            if (connectJob?.isActive != true) startRealtimeStatus(refreshImmediately = true)
            if (refreshOnForeground && _status.value.connectionState == EchoRemoteConnectionState.Connected) {
                refreshOnForeground = false
                refreshLibrary()
            }
        }
    }

    private var endpoint: EchoRemoteEndpoint? = null
    suspend fun searchTracksSnapshot(query: String): List<EchoRemoteTrack> {
        return searchTracksPage(query, 1, 30).first
    }

    /** Read-only search pages, independent of the library browser's query/state. */
    suspend fun searchTracksPage(query: String, page: Int, pageSize: Int): Pair<List<EchoRemoteTrack>, Int> {
        require(page > 0 && pageSize in 1..100)
        val target = checkNotNull(endpoint)
        val connection = connectGeneration
        check(status.value.connectionState == EchoRemoteConnectionState.Connected)
        val result = transport.fetchTracks(target, query.trim(), page, pageSize)
        check(connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target) &&
            status.value.connectionState == EchoRemoteConnectionState.Connected)
        return result.tracks to result.totalCount
    }
    fun librarySyncSession(): EchoLibrarySyncSession {
        val target = endpoint ?: error("PC is not connected")
        if (target.token.isBlank()) throw app.echo.android.model.connect.EchoSyncPairingRequiredException()
        val connection = connectGeneration
        fun assertCurrent() {
            check(connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target) &&
                status.value.connectionState == EchoRemoteConnectionState.Connected)
        }
        return object : EchoLibrarySyncSession {
            override suspend fun personalState(): app.echo.android.model.connect.EchoPersonalState {
                assertCurrent(); return transport.personalState(target).also { assertCurrent() }
            }
            override suspend fun importPersonalState(expectedRevision: String, state: app.echo.android.model.connect.EchoPersonalState): app.echo.android.model.connect.EchoPersonalStateResult {
                assertCurrent(); return transport.importPersonalState(target, expectedRevision, state).also { assertCurrent() }
            }
            override suspend fun snapshot(key: String): app.echo.android.model.connect.EchoSyncState { assertCurrent(); return transport.syncSnapshot(target,key).also { assertCurrent() } }
            override suspend fun replace(expected: String,desired: app.echo.android.model.connect.EchoSyncState): app.echo.android.model.connect.EchoSyncApplyResult { assertCurrent(); return transport.syncReplace(target,expected,desired).also { assertCurrent() } }
            override suspend fun collections(): List<app.echo.android.model.connect.EchoSyncCollection> {
                assertCurrent(); return transport.syncCollections(target).also { assertCurrent() }
            }
            override suspend fun exportBatch(collection: app.echo.android.model.connect.EchoSyncCollection, offset: Int): app.echo.android.model.connect.EchoSyncBatch {
                assertCurrent(); return transport.syncExportBatch(target, collection, offset).also { assertCurrent() }
            }
            override suspend fun importBatch(batch: app.echo.android.model.connect.EchoSyncBatch, preview: Boolean): app.echo.android.model.connect.EchoSyncBatchResult {
                assertCurrent(); return transport.syncImportBatch(target, batch, preview).also { assertCurrent() }
            }
        }
    }
    private var connectJob: Job? = null
    private var statusPollJob: Job? = null
    private var foregroundRefreshJob: Job? = null
    private var eventSession: EchoLinkEventSession? = null
    private var pollingIntervalMs = statusPollIntervalMs
    private var libraryRefreshJob: Job? = null
    private var libraryRefreshPriority: MutableStateFlow<EchoLibraryCategory?>? = null
    private var browseTrackPage: CachedBrowseTrackPage? = null
    private var playlistRefreshJob: Job? = null
    private var albumRefreshJob: Job? = null
    private var trackLoadMoreJob: Job? = null
    private var albumLoadMoreJob: Job? = null
    private var playlistLoadMoreJob: Job? = null
    private var nextTrackPage = 0
    private var nextAlbumPage = 0
    private var nextPlaylistPage = 0
    private var phonePlaybackJob: Job? = null
    private var playOnPhoneGeneration = 0L
    private var connectGeneration = 0L
    private val streamCacheLock = Any()
    private val streamCache = object : LinkedHashMap<String, CachedEchoLinkStream>(
        EchoLinkStreamCachePolicy.MaxEntries,
        0.75f,
        true,
    ) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, CachedEchoLinkStream>?): Boolean =
            size > EchoLinkStreamCachePolicy.MaxEntries
    }
    private var statusRefreshGeneration = 0L
    private var commandGeneration = 0L
    private var lastCommandError: String? = null
    private var libraryRefreshGeneration = 0L
    private var playlistRefreshGeneration = 0L
    private var albumRefreshGeneration = 0L

    fun connectManual(
        address: String,
        token: String,
        refreshLibraryOnConnect: Boolean = true,
        supportsV2Events: Boolean = false,
    ) {
        val parsed = EchoPairingParser.parseManual(address, token)
            ?.copy(supportsV2Events = supportsV2Events)
        if (parsed == null) {
            _status.update {
                it.copy(
                    connectionState = EchoRemoteConnectionState.Error,
                    error = text(R.string.connect_invalid_pairing),
                )
            }
            return
        }
        connect(parsed, refreshLibraryOnConnect)
    }

    fun pair(endpoint: EchoRemoteEndpoint, refreshLibraryOnConnect: Boolean = true) {
        connect(endpoint, refreshLibraryOnConnect)
    }

    fun connect(nextEndpoint: EchoRemoteEndpoint, refreshLibraryOnConnect: Boolean = true) {
        if (appContext != null && echoAddressNeedsLocalNetworkAccess("${nextEndpoint.scheme}://${if (':' in nextEndpoint.host) "[${nextEndpoint.host}]" else nextEndpoint.host}:${nextEndpoint.port}") &&
            !appContext.hasEchoLocalNetworkAccess()) {
            disconnect()
            _status.update { it.copy(connectionState = EchoRemoteConnectionState.Error,
                error = text(R.string.connect_local_network_permission)) }
            return
        }
        authRejected = false
        bridgeFolders.reset()
        browseTrackPage = null
        refreshOnForeground = refreshLibraryOnConnect
        pollFailures = 0
        clearStreamCache()
        if (!EchoLinkRequestPolicy.isSameEndpoint(endpoint, nextEndpoint)) {
            _library.value = EchoRemoteLibraryState()
        }
        noticeGate.clear()
        controls.bind(nextEndpoint)
        controls.setActive(foreground)
        val generation = ++connectGeneration
        queueBrowser.cancel(clear = true)
        lastCommandError = null
        connectJob?.cancel()
        endpoint = nextEndpoint
        stopEventStream()
        statusPollJob?.cancel()
        statusRefreshGeneration += 1
        libraryRefreshGeneration += 1
        foregroundRefreshJob?.cancel()
        libraryRefreshJob?.cancel()
        libraryRefreshJob = null
        libraryRefreshPriority = null
        cancelCollectionLoads()
        playlistRefreshGeneration += 1
        playlistRefreshJob?.cancel()
        playlistRefreshJob = null
        albumRefreshGeneration += 1
        albumRefreshJob?.cancel()
        albumRefreshJob = null
        playOnPhoneGeneration += 1
        phonePlaybackJob?.cancel()
        phonePlaybackJob = null
        _status.update {
            it.copy(
                connectionState = EchoRemoteConnectionState.Connecting,
                endpoint = nextEndpoint,
                connectionId = generation,
                supportsPhonePresence = false,
                error = null,
            )
        }
        connectJob = scope.launch {
            var pairingAttempt = 0
            var target: EchoRemoteEndpoint? = null
            while (isActive && target == null) {
                if (!EchoLinkRequestPolicy.shouldApplyResolvedPlay(generation, connectGeneration)) {
                    return@launch
                }
                val paired = runSuspendCatching { transport.completePairing(nextEndpoint) }
                target = paired.getOrNull()
                if (target == null) {
                    pairingAttempt += 1
                    val pairingError = paired.exceptionOrNull()
                        ?: EchoLinkHttpException("PC ECHO pairing failed")
                    if (EchoLinkRequestPolicy.shouldFailPairingAfterAttempts(pairingAttempt)) {
                        markConnectionError(nextEndpoint, pairingError)
                        return@launch
                    }
                    markReconnecting(nextEndpoint, pairingError)
                    delay(connectRetryDelayMs)
                }
            }
            val resolvedTarget = target ?: return@launch
            if (!EchoLinkRequestPolicy.shouldApplyResolvedPlay(generation, connectGeneration)) {
                return@launch
            }
            endpoint = resolvedTarget
            // The pair exchange replaces a short-lived secret with the actual access token.
            controls.bind(resolvedTarget)
            _status.update { current ->
                current.copy(endpoint = resolvedTarget)
            }

            var statusAttempt = 0
            while (isActive) {
                if (!EchoLinkRequestPolicy.shouldApplyResolvedPlay(generation, connectGeneration)) {
                    return@launch
                }
                val status = runSuspendCatching { transport.fetchStatus(resolvedTarget) }
                status.onSuccess { response ->
                    if (!EchoLinkRequestPolicy.shouldApplyResolvedPlay(generation, connectGeneration)) {
                        return@launch
                    }
                    applyStatus(resolvedTarget, response)
                    if (!refreshLibraryOnConnect) {
                        _library.value = EchoRemoteLibraryState()
                    }
                    startRealtimeStatus()
                    return@launch
                }
                if (rejectAuthentication(resolvedTarget, status.exceptionOrNull())) return@launch
                statusAttempt += 1
                if (statusAttempt == 1) {
                    markReconnecting(resolvedTarget, status.exceptionOrNull())
                    delay(connectRetryDelayMs)
                    continue
                }
                markReconnecting(resolvedTarget, status.exceptionOrNull())
                startRealtimeStatus()
                return@launch
            }
        }
    }

    fun disconnect() {
        controls.bind(null)
        noticeGate.clear()
        bridgeFolders.reset()
        browseTrackPage = null
        queueBrowser.cancel(clear = true)
        lastCommandError = null
        refreshOnForeground = false
        connectGeneration += 1
        connectJob?.cancel()
        connectJob = null
        stopEventStream()
        statusPollJob?.cancel()
        statusPollJob = null
        foregroundRefreshJob?.cancel()
        foregroundRefreshJob = null
        statusRefreshGeneration += 1
        libraryRefreshGeneration += 1
        libraryRefreshJob?.cancel()
        libraryRefreshJob = null
        libraryRefreshPriority = null
        cancelCollectionLoads()
        playlistRefreshGeneration += 1
        playlistRefreshJob?.cancel()
        playlistRefreshJob = null
        albumRefreshGeneration += 1
        albumRefreshJob?.cancel()
        albumRefreshJob = null
        playOnPhoneGeneration += 1
        phonePlaybackJob?.cancel()
        phonePlaybackJob = null
        endpoint = null
        clearStreamCache()
        _status.value = EchoRemoteStatus()
        _library.value = EchoRemoteLibraryState()
    }

    fun ingest(message: EchoRemoteMessage) {
        when (message) {
            is EchoRemoteMessage.StatusSnapshot -> {
                val target = endpoint ?: return
                val playback = mergeEchoLinkSnapshot(controls.confirmedSnapshot, message)
                statusRefreshGeneration += 1
                applyStatus(
                    target,
                    EchoLinkStatusResponse(deviceName = target.name, playback = playback),
                )
            }

            is EchoRemoteMessage.Error -> _status.update {
                it.copy(connectionState = EchoRemoteConnectionState.Error, error = message.message)
            }

            is EchoRemoteMessage.Command,
            EchoRemoteMessage.Ping,
            EchoRemoteMessage.Pong,
            -> Unit
        }
    }

    fun send(command: EchoRemoteCommand, onSuccess: () -> Unit = {}) {
        if (command is EchoRemoteCommand.SetVolume && !_status.value.playback.volumeControlEnabled) {
            _status.update { it.copy(error = text(R.string.connect_volume_locked)) }
            return
        }
        val target = endpoint ?: run {
            _status.update {
                it.copy(
                    connectionState = EchoRemoteConnectionState.Error,
                    error = text(R.string.connect_not_connected),
                )
            }
            return
        }
        if (authRejected || target.libraryOnly) return
        lastCommandError = null
        _status.update { it.copy(error = null) }
        if (controls.request(command, onSuccess)) {
            if (_status.value.connectionState != EchoRemoteConnectionState.Connected)
                notice("control:queued", text(R.string.remote_control_queued))
            return
        }
        controls.clear()
        if (_status.value.connectionState != EchoRemoteConnectionState.Connected) {
            notice("relative:offline", text(R.string.remote_control_relative_offline))
            return
        }
        val connection = connectGeneration
        scope.launch { dispatchCommand(target, command, onSuccess, connection = connection) }
    }

    fun refreshLibrary(query: String = _library.value.query) = refreshLibrary(query, EchoLibraryCategory.Songs)

    fun prioritizeLibraryCategory(category: EchoLibraryCategory) {
        libraryRefreshPriority?.update { pending -> pending?.let { libraryPriority(category) } }
    }

    private fun libraryPriority(category: EchoLibraryCategory): EchoLibraryCategory = when (category) {
        EchoLibraryCategory.Albums -> if (_library.value.albumsUnavailable) EchoLibraryCategory.Songs else category
        EchoLibraryCategory.Playlists -> category
        else -> EchoLibraryCategory.Songs
    }

    fun refreshLibrary(query: String, category: EchoLibraryCategory) {
        val target = endpoint ?: run {
            _library.update {
                it.copy(
                    isLoading = false,
                    error = text(R.string.connect_not_connected),
                )
            }
            return
        }
        val snapshot = _library.value
        if (libraryRefreshJob?.isActive == true && snapshot.isLoading && snapshot.query.trim() == query.trim()) return
        playlistRefreshGeneration += 1
        playlistRefreshJob?.cancel()
        playlistRefreshJob = null
        albumRefreshGeneration += 1
        albumRefreshJob?.cancel()
        albumRefreshJob = null
        val generation = ++libraryRefreshGeneration
        cancelCollectionLoads()
        val cachedBrowse = browseTrackPage?.takeIf { query.isBlank() && it.fetchedAt.elapsedNow() < 30.seconds }?.page
        _library.update { current ->
            val sameQuery = current.query.trim() == query.trim()
            val keepTracks = sameQuery ||
                EchoLinkLibraryQueryPolicy.shouldKeepLoadedTracksForQuery(query, current.tracks.size)
            current.copy(
                isLoading = true,
                isLoadingMore = keepTracks && !sameQuery,
                query = query,
                tracks = if (keepTracks) current.tracks else cachedBrowse?.tracks.orEmpty(),
                trackResultQuery = if (keepTracks) current.trackResultQuery else cachedBrowse?.let { "" },
                albums = if (sameQuery) current.albums else emptyList(),
                albumTotalCount = if (sameQuery) current.albumTotalCount else 0,
                albumTracks = emptyMap(),
                loadingAlbumId = null,
                playlists = if (sameQuery) current.playlists else emptyList(),
                playlistTotalCount = if (sameQuery) current.playlistTotalCount else 0,
                playlistTracks = emptyMap(),
                loadingPlaylistId = null,
                totalCount = if (keepTracks) current.totalCount else cachedBrowse?.totalCount ?: 0,
                error = null,
            )
        }
        libraryRefreshJob?.cancel()
        // 只发布第一页。后面的页等列表滚到末尾再取，避免整库进内存。
        if (category == EchoLibraryCategory.Folders) bridgeFolders.search(query)
        val priority = MutableStateFlow<EchoLibraryCategory?>(libraryPriority(category))
        libraryRefreshPriority = priority
        libraryRefreshJob = scope.launch {
            fun isCurrentRefresh(): Boolean =
                endpoint?.id == target.id && generation == libraryRefreshGeneration

            // PC library queries contend for the same service. Let the visible collection finish first.
            fun launchCollection(category: EchoLibraryCategory, load: suspend () -> Unit) = launch {
                priority.first { it == null || it == category }
                try {
                    load()
                } finally {
                    priority.value = null
                }
            }

            launchCollection(EchoLibraryCategory.Playlists) {
                runSuspendCatching {
                    transport.fetchPlaylists(target, query, page = 1, pageSize = PcPlaylistPageSize)
                }.onSuccess { page ->
                    if (!isCurrentRefresh()) return@onSuccess
                    nextPlaylistPage = page.nextPage
                    _library.update {
                        it.copy(
                            playlists = page.playlists,
                            playlistTotalCount = playlistBrowseCount(page.playlists.size, page.nextPage),
                        )
                    }
                }.onFailure { error ->
                    if (isCurrentRefresh()) _library.update { it.copy(error = error.userMessage()) }
                }
            }
            if (!_library.value.albumsUnavailable) {
                launchCollection(EchoLibraryCategory.Albums) {
                    runSuspendCatching {
                        transport.fetchAlbums(target, query, page = 1, pageSize = PcLibraryPageSize)
                    }.onSuccess { page ->
                        if (!isCurrentRefresh()) return@onSuccess
                        nextAlbumPage = if (page.albums.size < page.totalCount) 2 else 0
                        _library.update {
                            it.copy(
                                albums = page.albums,
                                albumTotalCount = page.totalCount.coerceAtLeast(page.albums.size),
                                albumsUnavailable = false,
                            )
                        }
                    }.onFailure { error ->
                        if (isCurrentRefresh()) {
                            _library.update { current ->
                                current.copy(
                                    albums = emptyList(),
                                    albumTotalCount = 0,
                                    albumsUnavailable = EchoLinkRequestPolicy.shouldMarkAlbumsUnavailable(
                                        collectionNotFound = error.isEchoLinkNotFound(),
                                    ),
                                    error = if (error.isEchoLinkNotFound()) current.error else error.userMessage(),
                                )
                            }
                        }
                    }
                }
            }
            launchCollection(EchoLibraryCategory.Songs) {
                val firstPage = runSuspendCatching {
                    transport.fetchTracks(target, query, page = 1, pageSize = PcLibraryPageSize)
                }.getOrElse { error ->
                    if (isCurrentRefresh()) _library.update { it.copy(isLoading = false, isLoadingMore = false, error = error.userMessage()) }
                    return@launchCollection
                }
                if (!isCurrentRefresh()) return@launchCollection
                if (query.isBlank()) browseTrackPage = CachedBrowseTrackPage(firstPage, TimeSource.Monotonic.markNow())

                val previousTracks = _library.value.tracks
                val keepPrevious = EchoLinkLibraryQueryPolicy.shouldKeepPreviousTracksOnEmptyRemotePage(
                    query = query,
                    remoteTrackCount = firstPage.tracks.size,
                    previousTrackCount = previousTracks.size,
                )
                val loadedTracks = if (keepPrevious) previousTracks else firstPage.tracks
                val totalCount = if (keepPrevious) {
                    _library.value.totalCount.coerceAtLeast(loadedTracks.size)
                } else {
                    firstPage.totalCount.coerceAtLeast(loadedTracks.size)
                }
                nextTrackPage = if (!keepPrevious && loadedTracks.size < totalCount) 2 else 0
                // 保留并发打开的歌单曲目，不能把整个曲库状态覆盖掉。
                _library.update { current ->
                    current.copy(
                        isLoading = false,
                        isLoadingMore = false,
                        query = query,
                        tracks = loadedTracks,
                        trackResultQuery = query.trim().takeUnless { keepPrevious },
                        totalCount = totalCount,
                    )
                }
            }
        }
    }

    fun loadMoreTracks() {
        loadMoreCollection(
            nextPage = nextTrackPage,
            loaded = _library.value.tracks.size,
            total = _library.value.totalCount,
            active = trackLoadMoreJob,
            onJob = { trackLoadMoreJob = it },
            onAdvance = { nextTrackPage = it },
            fetch = { target, query, page ->
                transport.fetchTracks(target, query, page, PcLibraryPageSize)
            },
            append = { current, page ->
                val tracks = current.tracks + page.tracks
                current.copy(
                    tracks = tracks,
                    totalCount = page.totalCount.coerceAtLeast(tracks.size),
                )
            },
            itemCount = { page -> page.tracks.size },
            isComplete = { state -> state.tracks.size >= state.totalCount },
        )
    }

    fun loadMoreAlbums() {
        if (_library.value.albumsUnavailable) return
        loadMoreCollection(
            nextPage = nextAlbumPage,
            loaded = _library.value.albums.size,
            total = _library.value.albumTotalCount,
            active = albumLoadMoreJob,
            onJob = { albumLoadMoreJob = it },
            onAdvance = { nextAlbumPage = it },
            fetch = { target, query, page ->
                transport.fetchAlbums(target, query, page, PcLibraryPageSize)
            },
            append = { current, page ->
                val albums = current.albums + page.albums
                current.copy(
                    albums = albums,
                    albumTotalCount = page.totalCount.coerceAtLeast(albums.size),
                )
            },
            itemCount = { page -> page.albums.size },
            isComplete = { state -> state.albums.size >= state.albumTotalCount },
        )
    }

    fun loadMorePlaylists() {
        loadMoreCollection(
            nextPage = nextPlaylistPage,
            maxPcPages = EchoLinkMaxLibraryPages,
            loaded = _library.value.playlists.size,
            total = _library.value.playlistTotalCount,
            active = playlistLoadMoreJob,
            onJob = { playlistLoadMoreJob = it },
            onAdvance = { nextPlaylistPage = it },
            fetch = { target, query, page ->
                transport.fetchPlaylists(target, query, page, PcPlaylistPageSize)
            },
            append = { current, page ->
                val playlists = current.playlists + page.playlists
                current.copy(
                    playlists = playlists,
                    playlistTotalCount = playlistBrowseCount(playlists.size, page.nextPage),
                )
            },
            itemCount = { page -> page.playlists.size },
            isComplete = { state -> state.playlists.size >= state.playlistTotalCount },
            nextPageAfter = { page -> page.nextPage },
        )
    }

    private fun <T> loadMoreCollection(
        nextPage: Int,
        loaded: Int,
        total: Int,
        active: Job?,
        onJob: (Job?) -> Unit,
        onAdvance: (Int) -> Unit,
        fetch: suspend (EchoRemoteEndpoint, String, Int) -> T,
        append: (EchoRemoteLibraryState, T) -> EchoRemoteLibraryState,
        itemCount: (T) -> Int,
        isComplete: (EchoRemoteLibraryState) -> Boolean,
        maxPcPages: Int = PcLibraryMaxBrowsePages,
        nextPageAfter: (T) -> Int? = { null },
    ) {
        if (nextPage < 2 || active?.isActive == true) return
        if (total in 1..loaded) {
            onAdvance(0)
            return
        }
        val target = endpoint ?: return
        val maxPages = if (target.libraryOnly) EchoLinkMaxLibraryPages else maxPcPages
        if (nextPage > maxPages) {
            onAdvance(0)
            _library.update {
                it.copy(
                    isLoadingMore = false,
                    error = text(R.string.connect_library_partial, loaded, total.coerceAtLeast(loaded)),
                )
            }
            return
        }
        val generation = libraryRefreshGeneration
        val query = _library.value.query
        onJob(scope.launch {
            _library.update { it.copy(isLoadingMore = true, error = null) }
            val result = runSuspendCatching { fetch(target, query, nextPage) }
            if (endpoint?.id != target.id || generation != libraryRefreshGeneration) return@launch
            result.onSuccess { page ->
                val followingPage = nextPageAfter(page)
                if (itemCount(page) <= 0 && followingPage != 0) {
                    // A premature empty page must remain retryable and cannot look complete.
                    _library.update { it.copy(isLoadingMore = false,
                        error = text(R.string.connect_library_partial, loaded, total.coerceAtLeast(loaded))) }
                    return@onSuccess
                }
                if (endpoint?.id != target.id || generation != libraryRefreshGeneration) return@onSuccess
                _library.update { current -> append(current, page).copy(isLoadingMore = false) }
                if (generation != libraryRefreshGeneration) return@onSuccess
                onAdvance(followingPage ?: if (isComplete(_library.value)) 0 else nextPage + 1)
            }.onFailure { error ->
                // Keep the failed cursor. UI prefetch pauses on error; an explicit retry resumes here.
                _library.update { it.copy(isLoadingMore = false, error = error.userMessage()) }
            }
        })
    }

    private fun collectionLoadActive(): Boolean =
        trackLoadMoreJob?.isActive == true ||
            albumLoadMoreJob?.isActive == true ||
            playlistLoadMoreJob?.isActive == true

    private fun cancelCollectionLoads() {
        trackLoadMoreJob?.cancel()
        trackLoadMoreJob = null
        albumLoadMoreJob?.cancel()
        albumLoadMoreJob = null
        playlistLoadMoreJob?.cancel()
        playlistLoadMoreJob = null
        nextTrackPage = 0
        nextAlbumPage = 0
        nextPlaylistPage = 0
    }

    suspend fun loadPlaylistArtwork(playlist: EchoRemotePlaylist): String? {
        val target = endpoint ?: return null
        val generation = libraryRefreshGeneration
        val cover = runSuspendCatching {
            playlistArtwork.resolve(target, generation, playlist) { _library.value.playlistTracks[playlist.id] }
        }.getOrNull()
        return cover?.takeIf { generation == libraryRefreshGeneration }
    }

    fun refreshPlaylistTracks(playlist: EchoRemotePlaylist) {
        val generation = ++playlistRefreshGeneration
        playlistRefreshJob?.cancel()
        playlistRefreshJob = null
        val target = endpoint ?: run {
            _library.update {
                it.copy(
                    error = text(R.string.connect_not_connected),
                )
            }
            return
        }
        if (playlist.id.isBlank()) {
            _library.update {
                it.copy(
                    error = text(R.string.connect_playlist_missing_id),
                )
            }
            return
        }
        val knownTracks = _library.value.playlistTracks[playlist.id] ?: playlist.tracks
        if (
            !EchoLinkLibraryQueryPolicy.shouldFetchPlaylistTracks(
                knownTrackCount = knownTracks.size,
                declaredTrackCount = playlist.trackCount,
            )
        ) {
            _library.update { current ->
                current.copy(
                    playlistTracks = current.playlistTracks + (playlist.id to knownTracks),
                    loadingPlaylistId = null,
                    error = null,
                )
            }
            return
        }
        _library.update { it.copy(loadingPlaylistId = playlist.id, error = null) }
        playlistRefreshJob = scope.launch {
            runSuspendCatching {
                fetchAllPlaylistTracks { page ->
                    transport.fetchPlaylistTracks(target, playlist.id, page, PcPlaylistTrackPageSize)
                }
            }
                .onSuccess { page ->
                    if (
                        endpoint?.id == target.id &&
                        generation == playlistRefreshGeneration
                    ) {
                        _library.update { current ->
                            current.copy(
                                playlistTracks = current.playlistTracks + (playlist.id to page.tracks),
                                loadingPlaylistId = null,
                                error = null,
                            )
                        }
                    }
                }
                .onFailure { error ->
                    if (
                        endpoint?.id == target.id &&
                        generation == playlistRefreshGeneration
                    ) {
                        _library.update {
                            it.copy(loadingPlaylistId = null, error = error.userMessage())
                        }
                    }
                }
        }
    }

    fun refreshAlbumTracks(album: EchoRemoteAlbum) {
        val generation = ++albumRefreshGeneration
        albumRefreshJob?.cancel()
        albumRefreshJob = null
        val target = endpoint ?: run {
            _library.update {
                it.copy(
                    error = text(R.string.connect_not_connected),
                )
            }
            return
        }
        if (album.id.isBlank()) {
            _library.update {
                it.copy(
                    error = text(R.string.connect_album_missing_id),
                )
            }
            return
        }
        val knownTracks = _library.value.albumTracks[album.id] ?: album.tracks
        if (
            !EchoLinkLibraryQueryPolicy.shouldFetchPlaylistTracks(
                knownTrackCount = knownTracks.size,
                declaredTrackCount = album.trackCount,
            )
        ) {
            _library.update { current ->
                current.copy(
                    albumTracks = current.albumTracks + (album.id to knownTracks),
                    loadingAlbumId = null,
                    error = null,
                )
            }
            return
        }
        _library.update { it.copy(loadingAlbumId = album.id, error = null) }
        albumRefreshJob = scope.launch {
            runSuspendCatching { fetchAllAlbumTracks(target, album.id) }
                .onSuccess { page ->
                    if (endpoint?.id == target.id && generation == albumRefreshGeneration) {
                        _library.update { current ->
                            current.copy(
                                albumTracks = current.albumTracks + (album.id to page.tracks),
                                loadingAlbumId = null,
                                error = null,
                            )
                        }
                    }
                }
                .onFailure { error ->
                    if (endpoint?.id == target.id && generation == albumRefreshGeneration) {
                        _library.update {
                            it.copy(
                                loadingAlbumId = null,
                                error = error.userMessage(),
                            )
                        }
                    }
                }
        }
    }

    fun refreshFolders(path: String = _library.value.folderPath) = bridgeFolders.refresh(path)

    fun changeFolderPage(page: Int) = bridgeFolders.changePage(page)

    fun changeFolderSort(sort: app.echo.android.model.library.FolderSortMode) = bridgeFolders.changeSort(sort)

    suspend fun linkedLikedTracks(): List<EchoRemoteTrack> {
        val target = endpoint ?: throw EchoLinkHttpException(text(R.string.connect_not_connected))
        val connection = connectGeneration
        return fetchAllPlaylistTracks { page ->
            val result = transport.fetchLikedTracks(target, page)
            check(connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target))
            result
        }.tracks
    }

    fun playQueueOnPc(tracks: List<EchoRemoteTrack>, startIndex: Int = 0) {
        val ids = EchoLinkLibraryQueryPolicy.playableLinkedPcTrackIds(tracks)
        if (ids.isEmpty()) {
            _library.update {
                it.copy(
                    error = text(R.string.connect_queue_no_ids),
                )
            }
            return
        }
        val index = if (tracks.getOrNull(startIndex)?.id.isNullOrBlank()) 0
            else tracks.subList(0, startIndex).count { !it.id.isNullOrBlank() }
        send(EchoRemoteCommand.QueueReplace(trackIds = ids, startTrackId = ids[index], startIndex = index))
    }

    fun handoffPhoneQueueToPc(
        tracks: List<EchoRemoteTrack>,
        startIndex: Int,
        positionMs: Long,
        onFailure: (Throwable?) -> Unit = {},
        onSuccess: () -> Unit = {},
        sourceKey: String? = null,
        onAcceptedPlayback: (EchoRemotePlaybackSnapshot?) -> Unit = {},
    ): Job? {
        val startTrack = tracks.getOrNull(startIndex) ?: tracks.firstOrNull()
        val trackId = startTrack?.id?.takeIf { it.isNotBlank() } ?: run {
            _library.update {
                it.copy(
                    error = text(R.string.connect_track_missing_id_handoff),
                )
            }
            onFailure(null)
            return null
        }
        val target = endpoint ?: run {
            _status.update {
                it.copy(
                    connectionState = EchoRemoteConnectionState.Error,
                    error = text(R.string.connect_not_connected),
                )
            }
            onFailure(null)
            return null
        }
        if (!EchoLinkRequestPolicy.matchesPlaybackSource(target, sourceKey)) {
            onFailure(null)
            return null
        }
        if (tracks.size > 1 && !target.usesGpuiCompanion) {
            onFailure(EchoLinkAtomicQueueRequiredException(pcLibrary = true))
            return null
        }
        val command = if (tracks.size > 1) {
            val ids = tracks.mapNotNull { it.id?.takeIf(String::isNotBlank) }
            if (ids.size != tracks.size) {
                onFailure(EchoLinkAtomicQueueRequiredException(pcLibrary = true))
                return null
            }
            EchoRemoteCommand.QueueReplace(ids, trackId, startIndex.takeIf { it in ids.indices } ?: 0,
                positionMs = positionMs.coerceAtLeast(0L).takeIf { target.supportsCompanionPlaybackControls })
        } else EchoRemoteCommand.HandoffToPc(trackId, positionMs.coerceAtLeast(0L))
        val connection = connectGeneration
        return scope.launch {
            dispatchCommand(
                target = target,
                command = command,
                onSuccess = onSuccess,
                onFailure = onFailure,
                connection = connection,
                onAcceptedPlayback = onAcceptedPlayback,
            )
        }
    }

    fun castRemoteQueueToPc(
        items: List<EchoRemoteStreamItem>,
        startIndex: Int,
        positionMs: Long,
        onFailure: (Throwable?) -> Unit = {},
        onSuccess: () -> Unit = {},
        onAcceptedPlayback: (EchoRemotePlaybackSnapshot?) -> Unit = {},
    ): Job? {
        val startItem = items.getOrNull(startIndex) ?: items.firstOrNull()
        if (startItem == null || startItem.streamUrl.isBlank()) {
            val message = text(R.string.connect_no_local_cast_file)
            _library.update { it.copy(error = message) }
            _status.update { it.copy(error = message) }
            onFailure(null)
            return null
        }
        val target = endpoint ?: run {
            _status.update {
                it.copy(
                    connectionState = EchoRemoteConnectionState.Error,
                    error = text(R.string.connect_not_connected),
                )
            }
            onFailure(null)
            return null
        }
        val atomic = _status.value.playback.supportsAtomicPhoneQueue
        if (items.size > 1 && !atomic) {
            onFailure(EchoLinkAtomicQueueRequiredException(pcLibrary = false))
            return null
        }
        val command = if (atomic && (!target.usesGpuiCompanion || items.size > 1)) EchoRemoteCommand.QueueReplaceRemote(
            items = items,
            startTrackId = startItem.id,
            positionMs = positionMs.coerceAtLeast(0L),
            startIndex = if (startIndex in items.indices) startIndex else 0,
        ) else EchoRemoteCommand.PlayRemoteStream(
            streamUrl = startItem.streamUrl,
            positionMs = positionMs.coerceAtLeast(0L),
            track = startItem.toRemoteTrack(),
            audio = startItem.audio,
        )
        val connection = connectGeneration
        return scope.launch {
            dispatchCommand(target, command, onSuccess = onSuccess, onFailure = { error ->
                applyCastFailure(error)
                onFailure(error)
            }, connection = connection, onAcceptedPlayback = onAcceptedPlayback)
        }
    }

    /** Continue a confirmed queue handoff without seeking a different playback instance. */
    fun resumeAcceptedCast(target: EchoRemoteEndpoint, playbackId: String, positionMs: Long) {
        if (!target.usesGpuiCompanion || !target.supportsV2Events) return
        val connection = connectGeneration
        scope.launch {
            dispatchCommand(target, EchoRemoteCommand.SeekTo(positionMs, playbackId), connection = connection)
        }
    }

    fun playTrackOnPc(track: EchoRemoteTrack) {
        val trackId = track.id ?: run {
            _library.update {
                it.copy(
                    error = text(R.string.connect_track_missing_id_remote),
                )
            }
            return
        }
        send(EchoRemoteCommand.PlayTrackOnPc(trackId))
    }

    fun handoffToPc(track: EchoRemoteTrack, positionMs: Long, onSuccess: () -> Unit = {}) {
        val trackId = track.id ?: run {
            _library.update {
                it.copy(
                    error = text(R.string.connect_track_missing_id_handoff),
                )
            }
            return
        }
        send(EchoRemoteCommand.HandoffToPc(trackId, positionMs.coerceAtLeast(0L)), onSuccess)
    }

    fun playTrackOnPhone(
        track: EchoRemoteTrack,
        onTrackReady: (EchoTrack) -> Unit,
        onLyricsReady: (String, EchoRemoteLyrics) -> Unit = { _, _ -> },
    ) {
        playTracksOnPhone(
            tracks = listOf(track),
            startIndex = 0,
            onQueueReady = { queue, _ ->
                queue.firstOrNull()?.let(onTrackReady)
            },
            onLyricsReady = onLyricsReady,
        )
    }

    /** Invalidate an in-flight stream resolve without disconnecting or clearing the PC library. */
    fun cancelPhonePlaybackRequest() {
        playOnPhoneGeneration += 1
        phonePlaybackJob?.cancel()
        phonePlaybackJob = null
    }

    fun playTracksOnPhone(
        tracks: List<EchoRemoteTrack>,
        startIndex: Int,
        onQueueReady: (List<EchoTrack>, Int) -> Unit,
        onLyricsReady: (String, EchoRemoteLyrics) -> Unit = { _, _ -> },
    ) {
        val target = endpoint ?: run {
            _library.update {
                it.copy(
                    error = text(R.string.connect_not_connected),
                )
            }
            return
        }
        val generation = ++playOnPhoneGeneration
        phonePlaybackJob?.cancel()
        val requested = tracks.getOrNull(startIndex)
        if (requested?.id.isNullOrBlank() || !requested.canPlayOnPhone) {
            _library.update {
                it.copy(
                    error = text(R.string.connect_stream_unavailable),
                )
            }
            return
        }
        _library.update { it.copy(error = null) }
        val requestedId = requireNotNull(requested.id)
        phonePlaybackJob = scope.launch {
            val resolved = runSuspendCatching {
                // GPUI issues a bounded set of stream grants. A grant can disappear before its TTL after a restart or heavy browsing.
                val stream = resolveCachedStream(target, requestedId, forceRefresh = target.usesGpuiCompanion)
                val sourceKey = EchoLinkRequestPolicy.playbackSourceKey(target)
                withContext(Dispatchers.Default) {
                    val before = EchoLinkLibraryQueryPolicy.playableLinkedPhoneTracks(tracks.subList(0, startIndex))
                    val after = EchoLinkLibraryQueryPolicy.playableLinkedPhoneTracks(tracks.subList(startIndex + 1, tracks.size))
                    val queue = buildList(before.size + 1 + after.size) {
                        before.forEach { add(it.toPhonePlaybackTrack(sourceKey = sourceKey)) }
                        add(requested.toPhonePlaybackTrack(stream.streamUrl, stream.sourceRange, sourceKey))
                        after.forEach { add(it.toPhonePlaybackTrack(sourceKey = sourceKey)) }
                    }
                    queue to before.size
                }
            }
            if (!EchoLinkRequestPolicy.shouldApplyResolvedPlay(generation, playOnPhoneGeneration)) {
                return@launch
            }
            if (!EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) {
                return@launch
            }
            resolved.onSuccess { (queue, start) ->
                onQueueReady(queue, start)
                val lyrics = runSuspendCatching { transport.fetchLyrics(target, requestedId) }.getOrNull()
                if (lyrics != null && generation == playOnPhoneGeneration &&
                    EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) {
                    onLyricsReady(queue[start].id, lyrics)
                }
            }
                .onFailure { error ->
                    if (
                        EchoLinkRequestPolicy.shouldApplyResolvedPlay(generation, playOnPhoneGeneration) &&
                        EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)
                    ) {
                        _library.update { it.copy(error = error.userMessage()) }
                    }
                }
        }
    }

    private suspend fun fetchAllAlbumTracks(target: EchoRemoteEndpoint, id: String): EchoLinkTrackPage {
        val items = mutableListOf<EchoRemoteTrack>()
        var page = 1
        while (true) {
            val batch = transport.fetchAlbumTracks(target, id, page, PcPlaylistTrackPageSize)
            items += batch.tracks
            if (items.size >= batch.totalCount) {
                return EchoLinkTrackPage(items, batch.totalCount.coerceAtLeast(items.size))
            }
            if (batch.tracks.isEmpty()) throw EchoLinkHttpException(
                text(R.string.connect_library_partial, items.size, batch.totalCount))
            check(page++ < EchoLinkMaxLibraryPages) { "PC album exceeds the supported page limit" }
        }
    }

    private suspend fun fetchAllPlaylistTracks(fetchPage: suspend (Int) -> EchoLinkTrackPage): EchoLinkTrackPage {
        val items = mutableListOf<EchoRemoteTrack>()
        var page = 1
        while (true) {
            val batch = fetchPage(page)
            items += batch.tracks
            if (items.size >= batch.totalCount) {
                return EchoLinkTrackPage(items, batch.totalCount.coerceAtLeast(items.size))
            }
            if (batch.tracks.isEmpty()) throw EchoLinkHttpException(
                text(R.string.connect_library_partial, items.size, batch.totalCount))
            if (page++ >= EchoLinkMaxLibraryPages) throw EchoLinkHttpException(
                text(R.string.connect_library_partial, items.size, batch.totalCount),
            )
        }
    }

    private suspend fun dispatchCommand(
        target: EchoRemoteEndpoint,
        command: EchoRemoteCommand,
        onSuccess: () -> Unit = {},
        onFailure: (Throwable) -> Unit = {},
        connection: Long,
        onAcceptedPlayback: (EchoRemotePlaybackSnapshot?) -> Unit = {},
    ): Boolean {
        if (connection != connectGeneration || authRejected || target.libraryOnly ||
            !EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) return false
        when (command) {
            EchoRemoteCommand.Next, EchoRemoteCommand.Previous, EchoRemoteCommand.Stop,
            is EchoRemoteCommand.PlayQueueItem, is EchoRemoteCommand.RemoveQueueItem, is EchoRemoteCommand.PlayTrackOnPc,
            is EchoRemoteCommand.HandoffToPc, is EchoRemoteCommand.QueueReplace,
            is EchoRemoteCommand.PlayRemoteStream, is EchoRemoteCommand.QueueReplaceRemote -> controls.clear()
            else -> Unit
        }
        val generation = ++statusRefreshGeneration
        val commandRequest = ++commandGeneration
        lastCommandError = null
        _status.update { it.copy(error = null) }
        val result = runSuspendCatching {
            remoteCommandMutex.lock()
            try {
                // Queued commands must still belong to the active connection when the lock opens.
                if (connection != connectGeneration || authRejected ||
                    !EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) return false
                transport.sendCommand(target, command)
            } finally { remoteCommandMutex.unlock() }
        }
        result.onSuccess { response ->
            if (connection != connectGeneration || !EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) {
                return@onSuccess
            }
            onAcceptedPlayback(response?.playback)
            onSuccess()
            if (generation != statusRefreshGeneration) return@onSuccess
            if (response != null) {
                applyStatus(target, response)
            } else {
                refreshStatusOnce(target)
            }
        }.onFailure { error ->
            if (connection != connectGeneration) return@onFailure
            val statusCode = (error as? EchoLinkHttpException)?.statusCode
            if (EchoLinkRequestPolicy.shouldDisconnectOnCommandFailure(statusCode)) {
                rejectAuthentication(target, error)
                onFailure(error)
                return@onFailure
            }
            if (commandRequest == commandGeneration) {
                lastCommandError = error.userMessage()
                notice("command:${error.javaClass.simpleName}:${(error as? EchoLinkHttpException)?.statusCode}", lastCommandError!!)
                _status.update { current ->
                    current.copy(error = lastCommandError)
                }
                _library.update { current ->
                    current.copy(error = lastCommandError)
                }
            }
            onFailure(error)
        }
        return result.isSuccess &&
            connection == connectGeneration &&
            EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)
    }

    private fun applyCastFailure(error: Throwable) {
        val message = if (EchoLinkCastPolicy.isUnsupportedRemoteStreamCommand(error)) {
            text(R.string.connect_cast_unsupported)
        } else {
            error.userMessage()
        }
        _status.update { current -> current.copy(error = message) }
        _library.update { current -> current.copy(error = message) }
    }

    private fun startRealtimeStatus(refreshImmediately: Boolean = false) {
        val target = endpoint ?: return
        if ((!foreground && !backgroundConnectionRequired) || authRejected) return
        if (!foreground) {
            stopEventStream()
            startStatusPolling(backgroundStatusPollIntervalMs)
            return
        }
        if (refreshImmediately) {
            foregroundRefreshJob?.cancel()
            foregroundRefreshJob = scope.launch { refreshStatusOnce(target) }
        }
        if (target.supportsV2Events) {
            startStatusPolling(if (target.libraryOnly) backgroundStatusPollIntervalMs else statusPollIntervalMs)
            startEventStream(target)
        } else {
            stopEventStream()
            startStatusPolling(if (target.libraryOnly) backgroundStatusPollIntervalMs else statusPollIntervalMs)
        }
    }

    private fun startEventStream(target: EchoRemoteEndpoint) {
        stopEventStream()
        val connection = connectGeneration
        fun isCurrent(): Boolean = foreground && !authRejected &&
            connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)
        eventSession = EchoLinkEventSession(
            scope, transport, eventRetryDelayMs,
            onConnected = { if (isCurrent()) startStatusPolling(SseHeartbeatPollIntervalMs) },
            onEvent = { if (isCurrent()) ingest(it) },
            onFailure = { error ->
                if (!isCurrent() || rejectAuthentication(target, error)) {
                    false
                } else {
                    startStatusPolling(statusPollIntervalMs)
                    true
                }
            },
        ).also { it.start(target) }
    }

    private fun stopEventStream() {
        eventSession?.stop()
        eventSession = null
    }

    private fun startStatusPolling(intervalMs: Long = statusPollIntervalMs) {
        if (statusPollJob?.isActive == true && pollingIntervalMs == intervalMs) return
        statusPollJob?.cancel()
        if ((!foreground && !backgroundConnectionRequired) || authRejected) return
        pollingIntervalMs = intervalMs
        statusPollJob = scope.launch {
            while (isActive && (foreground || backgroundConnectionRequired) && !authRejected) {
                delay((intervalMs * (1L shl pollFailures.coerceAtMost(4))).coerceAtMost(60_000L))
                if (foregroundRefreshJob?.isActive != true) endpoint?.let { refreshStatusOnce(it) }
            }
        }
    }

    private suspend fun refreshStatusOnce(target: EchoRemoteEndpoint) {
        val connection = connectGeneration
        val generation = ++statusRefreshGeneration
        runSuspendCatching { transport.fetchStatus(target) }
            .onSuccess { response ->
                if (connection == connectGeneration && generation == statusRefreshGeneration &&
                    EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) {
                    applyStatus(target, response)
                }
            }
            .onFailure { error ->
                if (
                    connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target) &&
                    generation == statusRefreshGeneration
                ) {
                    if (rejectAuthentication(target, error)) return@onFailure
                    if (pollFailures == 0) clearStreamCache()
                    pollFailures += 1
                    _status.update { current ->
                        current.copy(
                            connectionState = EchoRemoteConnectionState.Reconnecting,
                            error = error.userMessage(),
                        )
                    }
                }
            }
    }

    private fun rejectAuthentication(target: EchoRemoteEndpoint, error: Throwable?): Boolean {
        if ((error as? EchoLinkHttpException)?.statusCode !in listOf(401, 403)) return false
        controls.clear()
        noticeGate.clear()
        authRejected = true
        statusPollJob?.cancel()
        foregroundRefreshJob?.cancel()
        stopEventStream()
        val message = if (target.token.isBlank()) R.string.connect_direct_unavailable else R.string.connect_auth_expired
        notice("auth", text(message))
        markConnectionError(target, EchoLinkHttpException(text(message)))
        clearStreamCache()
        return true
    }

    private fun applyStatus(target: EchoRemoteEndpoint, response: EchoLinkStatusResponse) {
        if (authRejected || !EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) return
        pollFailures = 0
        val previous = controls.confirmedSnapshot
        val playback = response.playback?.let { snapshot ->
            val trackId = snapshot.track?.id
            // The legacy Link queue and v2 session queue have different occurrence IDs.
            // A v1 read of the same track must not invalidate a seek bound to the v2 ID.
            val keepV2Queue = target.supportsV2Events && previous.queue.revision != null &&
                snapshot.queue.revision == null && trackId != null && trackId == previous.track?.id
            controls.observe(snapshot.copy(
                playbackOrder = snapshot.playbackOrder ?: previous.playbackOrder.takeIf { target.supportsV2Events },
                queue = if (keepV2Queue) previous.queue else snapshot.queue,
                queueIdentityAvailable = snapshot.queueIdentityAvailable || keepV2Queue,
                playbackEpoch = snapshot.playbackEpoch ?: previous.playbackEpoch,
                playlistRevision = snapshot.playlistRevision ?: previous.playlistRevision,
            ))
        } ?: controls.projected()
        val capableEndpoint = target.copy(libraryOnly = response.libraryOnly,
            supportsV2Events = target.supportsV2Events && !response.libraryOnly,
            usesGpuiCompanion = target.usesGpuiCompanion || response.usesGpuiCompanion,
            supportsCompanionPlaybackControls = target.supportsCompanionPlaybackControls || response.supportsCompanionPlaybackControls)
        val namedEndpoint = response.deviceName
            ?.takeIf { it.isNotBlank() }
            ?.let { capableEndpoint.copy(name = it) }
            ?: capableEndpoint
        endpoint = namedEndpoint
        controls.updateEndpoint(namedEndpoint)
        _status.update { current ->
            current.copy(
                connectionState = EchoRemoteConnectionState.Connected,
                endpoint = namedEndpoint,
                playback = playback,
                controlPending = controls.pending,
                error = lastCommandError,
                supportsPhonePresence = !response.libraryOnly && target.token.isNotBlank() &&
                    (response.supportsPhonePresence ?: current.supportsPhonePresence),
            )
        }
        if (previous.playbackEpoch != null && playback.playbackEpoch != previous.playbackEpoch) {
            clearStreamCache()
            queueBrowser.resetForServerRestart()
        } else if (playback.queueIdentityAvailable) {
            queueBrowser.observe(playback.queue.revision, playback.queue.currentQueueId)
        }
        val library = _library.value
        if (foreground && library.trackResultQuery != null && libraryRefreshJob?.isActive != true &&
            previous.playlistRevision != null && playback.playlistRevision != previous.playlistRevision) {
            refreshLibrary(library.query, EchoLibraryCategory.Playlists)
        }
        // Initial status attempts may fail before polling or SSE restores the connection.
        // Consume the pending library request on that recovery too, once the UI is visible.
        if (foreground && refreshOnForeground) {
            refreshOnForeground = false
            refreshLibrary()
        }
    }

    private fun markReconnecting(target: EchoRemoteEndpoint, error: Throwable?) {
        if (endpoint?.id != null && endpoint?.id != target.id) return
        endpoint = target
        _status.update { current ->
            current.copy(
                connectionState = EchoRemoteConnectionState.Reconnecting,
                endpoint = target,
                error = error?.userMessage(),
            )
        }
    }

    private fun markConnectionError(target: EchoRemoteEndpoint, error: Throwable) {
        if (endpoint?.id != target.id) return
        _status.update { current ->
            current.copy(
                connectionState = EchoRemoteConnectionState.Error,
                endpoint = target,
                error = error.userMessage(),
            )
        }
    }

    suspend fun resolvePhonePlaybackTrack(ref: app.echo.android.model.playback.EchoTrackRef): app.echo.android.model.playback.EchoTrackRef {
        val id = EchoLinkPlaybackUri.trackId(ref.id, ref.uri) ?: return ref
        val target = endpoint ?: return ref
        if (!EchoLinkRequestPolicy.matchesPlaybackSource(target, EchoLinkPlaybackUri.sourceKey(ref.id, ref.uri))) return ref
        val source = resolveCachedStream(target, id)
        return ref.copy(uri = source.streamUrl, clipStartMs = source.sourceRange?.startMs ?: 0L,
            clipEndMs = source.sourceRange?.endMs ?: 0L)
    }

    suspend fun resolvePhoneStreamUrl(
        trackId: String,
        previousStreamUrl: String? = null,
        sourceKey: String? = EchoLinkPlaybackUri.sourceKey("", previousStreamUrl.orEmpty()),
    ): String? {
        val target = endpoint ?: return null
        if (!EchoLinkRequestPolicy.matchesPlaybackSource(target, sourceKey)) return null
        val connection = connectGeneration
        if (trackId.isBlank()) return null
        return runSuspendCatching { resolveCachedStream(target, trackId, previousStreamUrl) }
            .getOrNull()
            ?.takeIf { connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target) }
            ?.streamUrl
            ?.takeIf { it.isNotBlank() }
    }

    suspend fun resolveSearchTrackOnPhone(track: EchoRemoteTrack): EchoTrack {
        val target = checkNotNull(endpoint)
        val connection = connectGeneration
        check(status.value.connectionState == EchoRemoteConnectionState.Connected)
        val stream = resolveCachedStream(target, checkNotNull(track.id).also { check(it.isNotBlank()) })
        check(connection == connectGeneration && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target) &&
            status.value.connectionState == EchoRemoteConnectionState.Connected)
        return track.toPhonePlaybackTrack(checkNotNull(stream.streamUrl).also { check(it.isNotBlank()) },
            stream.sourceRange, EchoLinkRequestPolicy.playbackSourceKey(target))
    }

    private suspend fun resolveCachedStream(
        target: EchoRemoteEndpoint,
        trackId: String,
        previousStreamUrl: String? = null,
        forceRefresh: Boolean = false,
    ): EchoLinkStreamResponse {
        val connection = connectGeneration
        val key = EchoLinkStreamCachePolicy.cacheKey(
            EchoLinkRequestPolicy.endpointIdentity(target),
            trackId,
        )
        val now = System.currentTimeMillis()
        val cached = synchronized(streamCacheLock) {
            if (previousStreamUrl != null && streamCache[key]?.streamUrl == previousStreamUrl) {
                streamCache.remove(key)
            }
            streamCache[key]
        }
        if (!forceRefresh && cached != null && EchoLinkStreamCachePolicy.isFresh(cached.expiresAtEpochMs, now)) {
            return EchoLinkStreamResponse(
                streamUrl = cached.streamUrl,
                track = null,
                expiresAtEpochMs = cached.expiresAtEpochMs,
                sourceRange = cached.sourceRange,
            )
        }
        val stream = transport.resolveStream(target, trackId)
        check(connection == connectGeneration && !authRejected && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target)) {
            "PC connection changed while resolving a stream"
        }
        rememberStream(key, stream)
        return stream
    }

    private fun rememberStream(key: String, stream: EchoLinkStreamResponse) {
        val url = stream.streamUrl.takeIf { it.isNotBlank() } ?: return
        val expiresAt = stream.expiresAtEpochMs
        if (!EchoLinkStreamCachePolicy.shouldCache(expiresAt)) return
        synchronized(streamCacheLock) {
            streamCache[key] = CachedEchoLinkStream(
                streamUrl = url,
                expiresAtEpochMs = requireNotNull(expiresAt),
                sourceRange = stream.sourceRange,
            )
        }
    }

    private fun clearStreamCache() {
        synchronized(streamCacheLock) { streamCache.clear() }
    }

    suspend fun fetchLyrics(trackId: String, sourceKey: String? = null): EchoRemoteLyrics? {
        val target = endpoint ?: return null
        if (!EchoLinkRequestPolicy.matchesPlaybackSource(target, sourceKey)) return null
        val connection = connectGeneration
        if (trackId.isBlank()) return null
        return runSuspendCatching { transport.fetchLyrics(target, trackId) }.getOrNull()
            ?.takeIf { connection == connectGeneration && !authRejected && EchoLinkRequestPolicy.isSameEndpoint(endpoint, target) }
    }

    private fun Throwable.userMessage(): String = when {
        this !is EchoLinkHttpException -> message?.takeIf { it.isNotBlank() } ?: text(R.string.connect_failed)
        message == "fixed_volume" -> text(R.string.connect_volume_locked)
        message == "playback_action_unavailable" -> text(R.string.connect_playback_unavailable)
        message == "main_window_unavailable" || message == "main_window_playback_controller_unavailable" -> text(R.string.connect_pc_player_unavailable)
        message == "main_window_playback_command_timeout" -> text(R.string.connect_command_timeout)
        message == "unknown_command" || message == "unsupported_playback_action" -> text(R.string.connect_action_update_pc)
        message == "playback_queue_session_conflict" || message == "stale_queue" -> text(R.string.connect_queue_changed)
        message == "stale_playback" -> text(R.string.connect_playback_unavailable)
        else -> message?.takeIf { it.isNotBlank() } ?: text(R.string.connect_failed)
    }

    private companion object {
        const val StatusPollIntervalMs = 5_000L
        const val SseHeartbeatPollIntervalMs = 30_000L
        const val PcLibraryPageSize = 100
        // Preserve the existing 20,000-row browse limit with smaller pages.
        const val PcLibraryMaxBrowsePages = 20_000 / PcLibraryPageSize
        const val PcPlaylistPageSize = 500
        const val PcPlaylistTrackPageSize = 500
    }
}

// The unfiltered PC count cannot be displayed as a count of local playlists.
private fun playlistBrowseCount(loaded: Int, nextPage: Int): Int =
    if (nextPage == 0) loaded else loaded + 1

private data class CachedBrowseTrackPage(val page: EchoLinkTrackPage, val fetchedAt: TimeMark)

private data class CachedEchoLinkStream(
    val sourceRange: app.echo.android.model.connect.EchoRemoteSourceRange? = null,
    val streamUrl: String,
    val expiresAtEpochMs: Long,
)

internal fun EchoRemoteTrack.toPhonePlaybackTrack(
    streamUrl: String? = null,
    range: app.echo.android.model.connect.EchoRemoteSourceRange? = sourceRange,
    sourceKey: String? = null,
): EchoTrack {
    val trackId = id?.takeIf { it.isNotBlank() } ?: requireNotNull(streamUrl).hashCode().toString()
    return EchoTrack(
        id = EchoLinkPlaybackUri.mediaId(trackId, sourceKey),
        uri = streamUrl ?: EchoLinkPlaybackUri.persistUri(trackId, sourceKey),
        title = title,
        artist = artist,
        album = album,
        artworkUri = artworkUrl,
        durationMs = durationMs,
        source = LibrarySource.EchoLink,
        clipStartMs = range?.startMs ?: 0L, clipEndMs = range?.endMs ?: 0L,
    )
}

private fun Throwable.isEchoLinkNotFound(): Boolean =
    (this as? EchoLinkHttpException)?.statusCode == 404

private suspend inline fun <T> runSuspendCatching(block: () -> T): Result<T> =
    try {
        Result.success(block())
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Throwable) {
        Result.failure(error)
    }
