package app.echo.android

import android.app.Application
import android.os.Build
import app.echo.android.connect.*
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoSharedLocalLibrary
import app.echo.android.data.EchoSharedLocalCatalog
import app.echo.android.lyrics.SharedPhoneLyricsResolver
import app.echo.android.model.connect.EchoPhoneLibraryRegistration
import app.echo.android.model.connect.EchoRemoteConnectionState
import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.error.EchoErrorLog
import app.echo.android.model.error.EchoErrorSource
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Explicit, process-owned sharing session. Closing it revokes all media URLs. */
class EchoPhoneLibrarySession(
    private val application: Application,
    private val client: EchoRemoteClient,
    private val scope: CoroutineScope,
    private val getPort: suspend () -> Int = { EchoLinkCastPolicy.PhoneLibraryPort },
) {
    private val state = MutableStateFlow("off")
    val status = state.asStateFlow()
    private val listeningPortState = MutableStateFlow<Int?>(null)
    val listeningPort = listeningPortState.asStateFlow()
    private var job: Job? = null
    private var server: EchoLinkCastServer? = null
    private var target: EchoRemoteEndpoint? = null
    private var registration: EchoPhoneLibraryRegistration? = null
    private var ready: CompletableDeferred<EchoPhoneLibraryRegistration>? = null
    private val sharingRequested = AtomicBoolean()
    private var preparingCast = false
    private var generation = 0
    private val routeDbDispatcher = Dispatchers.IO.limitedParallelism(2)
    private val publicationCache = object : LinkedHashMap<String, EchoLinkCastPublication>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, EchoLinkCastPublication>?): Boolean =
            size > MaxPublicationCacheEntries
    }

    fun start() {
        val connection = client.status.value
        connectionChanged(connection.endpoint, connection.connectionState)
        val endpoint = connection.endpoint
        if (endpoint == null || connection.connectionState != EchoRemoteConnectionState.Connected) {
            state.value = "connection_required"
            return
        }
        if (endpoint.libraryOnly) { state.value = "unsupported"; return }
        if (!sharingRequested.compareAndSet(false, true) && job?.isActive == true) return
        if (job?.isActive == true) {
            val published = registration
            if (published != null) EchoPhoneLibraryService.start(application, published.sessionId)
            state.value = if (ready?.isCompleted == true) "sharing" else "starting"
            return
        }
        begin(endpoint)
    }

    internal suspend fun prepareCast(
        endpoint: EchoRemoteEndpoint,
        publications: List<EchoLinkCastPublication>,
    ): EchoLinkCastPreparedQueue? {
        check(!preparingCast)
        preparingCast = true
        try {
            if (job?.isActive != true) begin(endpoint)
            val published = checkNotNull(ready).await()
            if (!EchoLinkRequestPolicy.isSameEndpoint(target, endpoint)) return null
            val active = server ?: return null
            val host = checkNotNull(java.net.URI(published.baseUrl).host)
            return active.prepare(publications, host, active.localPort, published.token)
        } finally {
            preparingCast = false
            stopIfUnused()
        }
    }

    internal fun commitCast(prepared: EchoLinkCastPreparedQueue): Boolean = server?.commit(prepared) == true

    internal fun rollbackCast(prepared: EchoLinkCastPreparedQueue) {
        server?.rollback(prepared)
        stopIfUnused()
    }

    internal fun clearCast() {
        server?.clear()
        stopIfUnused()
    }

    internal fun isCastIdle(nowMs: Long): Boolean = server?.isCastIdle(nowMs) == true

    private fun begin(endpoint: EchoRemoteEndpoint) {
        val current = ++generation
        if (sharingRequested.get()) state.value = "starting"
        target = endpoint
        val registered = CompletableDeferred<EchoPhoneLibraryRegistration>()
        ready = registered
        synchronized(publicationCache) { publicationCache.clear() }
        job = scope.launch {
            var ownedServer: EchoLinkCastServer? = null
            var stage = "route"
            try {
                val host = withContext(Dispatchers.IO) { EchoLinkLanAddresses.ipv4ForPeer(endpoint.host, endpoint.port) }
                    ?: error("no_lan")
                stage = "server"
                val sharedPort = app.echo.android.model.connect.EchoLinkSharingPort.requireValid(getPort())
                val token = EchoLinkCastPolicy.newToken()
                val catalog by lazy { EchoSharedLocalLibrary(EchoLibraryDatabase.create(application)) }
                val categories by lazy { EchoSharedLocalCatalog(EchoLibraryDatabase.create(application)) }
                val lyrics by lazy { SharedPhoneLyricsResolver(application, catalog) }
                val readyRoutes = java.util.concurrent.atomic.AtomicReference<EchoPhoneLibraryRoutes?>(null)
                val artwork = EchoPhoneArtworkOpener(application)
                val created = EchoLinkCastServer(
                    openBody = EchoLinkCastMediaOpener(application.contentResolver),
                    allowedPeerHost = { endpoint.host },
                    bindHost = "0.0.0.0",
                    bindPort = sharedPort,
                    authenticatePeer = { path, headers -> readyRoutes.get()?.authenticatesPeer(path, headers) == true },
                    metadata = { path, headers -> if (sharingRequested.get()) readyRoutes.get()?.metadata(path, headers) else null },
                    resolvePublication = { path -> readyRoutes.get()?.publication(path) },
                    allowSharedPublication = sharingRequested::get,
                    openArtwork = artwork::open,
                    maxConnections = EchoLinkCastPolicy.PhoneLibraryMaxConnections,
                )
                ownedServer = created
                server = created
                val baseUrl = withContext(Dispatchers.IO) {
                    val port = created.start()
                    if (current == generation) listeningPortState.value = port
                    val url = EchoLinkCastPolicy.advertisedBaseUrl(host, port)
                    readyRoutes.set(EchoPhoneLibraryRoutes(token, url,
                        page = { query, offset, size -> runBlocking(routeDbDispatcher) {
                            val (rows, total) = catalog.page(query, offset, size)
                            val publications = rows.map(::publication)
                            synchronized(publicationCache) {
                                publications.forEach { publicationCache[it.trackId] = it }
                            }
                            EchoPhoneLibraryPage(publications, total)
                        } },
                        track = { id -> cachedPublication(id, catalog) },
                        catalog = { query -> runBlocking { categories.page(query) } },
                        lyrics = { id -> runBlocking { lyrics.read(id) } },
                    ))
                    url
                }
                val published = EchoPhoneLibraryRegistration(EchoLinkCastPolicy.newToken(), baseUrl, token, Build.MODEL.take(80))
                registration = published
                stage = "service"
                if (sharingRequested.get()) EchoPhoneLibraryService.start(application, published.sessionId)
                client.setBackgroundConnectionRequired(true)
                stage = "registration"
                maintainEchoPhoneLibraryLease(register = { client.registerPhoneLibrary(endpoint, published) }, onRenewed = {
                    ensureActive()
                    if (current != generation) throw CancellationException("Sharing session replaced")
                    registered.complete(published)
                    if (sharingRequested.get()) state.value = "sharing"
                })
            } catch (cancelled: CancellationException) {
                registered.cancel(cancelled)
                throw cancelled
            } catch (error: Exception) {
                registered.completeExceptionally(error)
                if (current == generation) {
                    val failure = when {
                        stage == "route" && error.message == "no_lan" -> "no_lan"
                        stage == "server" && error is java.net.BindException -> "port_unavailable"
                        stage == "service" -> "service_error"
                        else -> client.phoneLibraryFailureStatus(error)
                    }
                    if (sharingRequested.get()) state.value = failure
                    // Do not persist exception messages/URLs, which may include session credentials.
                    EchoErrorLog.record(EchoErrorSource.Connect, "Phone library sharing failed",
                        detail = "stage=$stage; reason=$failure; type=${error.javaClass.simpleName}")
                }
            } finally {
                ownedServer?.stop()
                if (current == generation) {
                    client.setBackgroundConnectionRequired(false)
                    synchronized(publicationCache) { publicationCache.clear() }
                    server = null
                    listeningPortState.value = null
                    EchoPhoneLibraryService.stop(application)
                }
            }
        }
    }

    fun connectionChanged(endpoint: EchoRemoteEndpoint?, connectionState: EchoRemoteConnectionState) {
        val currentTarget = target ?: return
        if (!shouldKeepEchoPhoneLibrarySharing(endpoint, currentTarget, connectionState)) {
            val wasActive = state.value == "starting" || state.value == "sharing"
            val previousStatus = state.value
            stopSession()
            state.value = if (wasActive) "connection_lost" else previousStatus
        }
    }

    fun serviceDestroyed(sessionId: String?) {
        if (sharingRequested.get() && sessionId != null && sessionId == registration?.sessionId &&
            state.value in listOf("starting", "sharing")) stop()
    }

    fun stop() {
        sharingRequested.set(false)
        state.value = "off"
        EchoPhoneLibraryService.stop(application)
        stopIfUnused()
    }

    private fun stopIfUnused() {
        if (target != null && !sharingRequested.get() && !preparingCast && server?.hasPublications != true) stopSession()
    }

    private fun stopSession() {
        generation++
        sharingRequested.set(false)
        client.setBackgroundConnectionRequired(false)
        ready?.cancel()
        ready = null
        job?.cancel()
        job = null
        server?.stop()
        server = null
        listeningPortState.value = null
        synchronized(publicationCache) { publicationCache.clear() }
        EchoPhoneLibraryService.stop(application)
        val oldTarget = target
        val oldRegistration = registration
        target = null
        registration = null
        state.value = "off"
        if (oldTarget != null && oldRegistration != null) scope.launch {
            try { client.unregisterPhoneLibrary(oldTarget, oldRegistration.sessionId) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* PC expires unreachable sessions after three minutes. */ }
        }
    }

    private fun publication(row: app.echo.android.data.LibraryTrackEntity) = EchoLinkCastPublication(
        token = "unused-local-publication", trackId = row.id, uri = app.echo.android.model.library.CueSheetPolicy.playbackUri(row.contentUri),
        title = row.title, artist = row.artist, album = row.album, durationMs = row.durationMs,
        mimeType = row.mimeType,
        artworkUrl = row.artworkUri?.takeIf(EchoLinkCastPolicy::isLocalFileUri),
        format = EchoLinkCastFormat.fromTrack(row.contentUri, row.mimeType, row.sampleRateHz, null, null, null),
        sourceRange = if (row.clipStartMs > 0 || row.clipEndMs > 0 || app.echo.android.model.library.CueSheetPolicy.isCueTrackId(row.id))
            app.echo.android.model.connect.EchoRemoteSourceRange(row.clipStartMs / 1000.0,
                row.clipEndMs.takeIf { it > row.clipStartMs }?.div(1000.0)) else null,
    )

    private fun cachedPublication(
        id: String,
        catalog: EchoSharedLocalLibrary,
    ): EchoLinkCastPublication? {
        synchronized(publicationCache) { publicationCache[id] }?.let { return it }
        val item = runCatching {
            runBlocking(routeDbDispatcher) { catalog.track(id)?.let(::publication) }
        }.getOrNull() ?: return null
        synchronized(publicationCache) { publicationCache[id] = item }
        return item
    }

    private companion object {
        const val MaxPublicationCacheEntries = 4096
    }
}
