package app.echo.android.connect

import app.echo.android.model.connect.EchoProtocolVersion
import app.echo.android.model.connect.EchoLinkPhonePresenceTrack
import app.echo.android.model.connect.EchoRemoteCommand
import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.connect.EchoRemoteAlbum
import app.echo.android.model.connect.EchoRemoteFolder
import app.echo.android.model.connect.EchoRemoteLyrics
import app.echo.android.model.connect.EchoRemoteMessage
import app.echo.android.model.connect.EchoRemotePlaybackSnapshot
import app.echo.android.model.connect.EchoRemotePlaybackState
import app.echo.android.model.connect.EchoRemotePlaylist
import app.echo.android.model.connect.EchoRemoteTrack
import java.io.IOException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlin.jvm.Volatile
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Response
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.sse.EventSource
import okhttp3.sse.EventSourceListener
import okhttp3.sse.EventSources
import org.json.JSONArray
import org.json.JSONObject

internal data class EchoLinkStatusResponse(
    val deviceName: String?,
    val playback: EchoRemotePlaybackSnapshot?,
    val libraryOnly: Boolean = false,
    // Null for partial updates such as playback commands or SSE snapshots.
    val supportsPhonePresence: Boolean? = null,
    val usesGpuiCompanion: Boolean = false,
    val supportsCompanionPlaybackControls: Boolean = false,
)

internal data class EchoLinkTrackPage(
    val tracks: List<EchoRemoteTrack>,
    val totalCount: Int,
)

internal data class EchoLinkAlbumPage(
    val albums: List<EchoRemoteAlbum>,
    val totalCount: Int,
)

internal data class EchoLinkFolderPage(
    val path: String,
    val folders: List<EchoRemoteFolder>,
    val tracks: List<EchoRemoteTrack>,
    val page: Int = 1,
    val pageSize: Int = 0,
    val folderTotalCount: Int = folders.size,
    val trackTotalCount: Int = tracks.size,
)

internal data class EchoLinkStreamResponse(
    val streamUrl: String,
    val track: EchoRemoteTrack?,
    val expiresAtEpochMs: Long? = null,
    val sourceRange: app.echo.android.model.connect.EchoRemoteSourceRange? = null,
)

internal interface EchoLinkTransport {
    suspend fun personalState(endpoint: EchoRemoteEndpoint): app.echo.android.model.connect.EchoPersonalState = throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun importPersonalState(endpoint: EchoRemoteEndpoint, expectedRevision: String, state: app.echo.android.model.connect.EchoPersonalState): app.echo.android.model.connect.EchoPersonalStateResult = throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun syncSnapshot(endpoint: EchoRemoteEndpoint,key: String): app.echo.android.model.connect.EchoSyncState = throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun syncReplace(endpoint: EchoRemoteEndpoint,expected: String,desired: app.echo.android.model.connect.EchoSyncState): app.echo.android.model.connect.EchoSyncApplyResult = throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun syncCollections(endpoint: EchoRemoteEndpoint): List<app.echo.android.model.connect.EchoSyncCollection> =
        throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun syncExportBatch(endpoint: EchoRemoteEndpoint, collection: app.echo.android.model.connect.EchoSyncCollection, offset: Int): app.echo.android.model.connect.EchoSyncBatch =
        throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun syncImportBatch(endpoint: EchoRemoteEndpoint, batch: app.echo.android.model.connect.EchoSyncBatch, preview: Boolean): app.echo.android.model.connect.EchoSyncBatchResult =
        throw app.echo.android.model.connect.EchoSyncUnsupportedException()
    suspend fun registerPhoneLibrary(endpoint: EchoRemoteEndpoint, registration: app.echo.android.model.connect.EchoPhoneLibraryRegistration) {
        throw EchoLinkHttpException("phone_library_unsupported", 404)
    }
    suspend fun unregisterPhoneLibrary(endpoint: EchoRemoteEndpoint, sessionId: String) {}
    suspend fun updatePhonePresence(endpoint: EchoRemoteEndpoint, track: EchoLinkPhonePresenceTrack?) {
        throw EchoLinkHttpException("phone_presence_unsupported", 404)
    }
    suspend fun completePairing(endpoint: EchoRemoteEndpoint): EchoRemoteEndpoint
    suspend fun fetchStatus(endpoint: EchoRemoteEndpoint): EchoLinkStatusResponse
    suspend fun createEventTicket(endpoint: EchoRemoteEndpoint): EchoLinkEventTicket
    fun subscribeEvents(
        endpoint: EchoRemoteEndpoint,
        ticket: EchoLinkEventTicket,
        onEvent: (EchoRemoteMessage) -> Unit,
        onClosed: (Throwable?) -> Unit,
    ): EchoLinkEventSubscription
    suspend fun sendCommand(endpoint: EchoRemoteEndpoint, command: EchoRemoteCommand): EchoLinkStatusResponse?
    suspend fun fetchPlaybackQueue(endpoint: EchoRemoteEndpoint, page: Int): app.echo.android.model.connect.EchoRemoteQueueState =
        throw EchoLinkHttpException("unknown_command", 404)
    suspend fun fetchTracks(endpoint: EchoRemoteEndpoint, query: String, page: Int, pageSize: Int): EchoLinkTrackPage
    suspend fun fetchPlaylists(endpoint: EchoRemoteEndpoint, query: String, page: Int, pageSize: Int): EchoLinkPlaylistPage
    suspend fun fetchPlaylistTracks(endpoint: EchoRemoteEndpoint, playlistId: String, page: Int, pageSize: Int): EchoLinkTrackPage
    suspend fun fetchLikedTracks(endpoint: EchoRemoteEndpoint, page: Int): EchoLinkTrackPage =
        throw EchoLinkHttpException("peer_catalog_requires_update", 404)
    suspend fun fetchAlbums(endpoint: EchoRemoteEndpoint, query: String, page: Int, pageSize: Int): EchoLinkAlbumPage
    suspend fun fetchAlbumTracks(endpoint: EchoRemoteEndpoint, albumId: String, page: Int, pageSize: Int): EchoLinkTrackPage
    suspend fun fetchFolders(endpoint: EchoRemoteEndpoint, path: String): EchoLinkFolderPage
    suspend fun fetchFolderPage(endpoint: EchoRemoteEndpoint, path: String, page: Int, query: String,
        sort: app.echo.android.model.library.FolderSortMode = app.echo.android.model.library.FolderSortMode.Path): EchoLinkFolderPage =
        fetchFolders(endpoint, path)
    suspend fun resolveStream(endpoint: EchoRemoteEndpoint, trackId: String): EchoLinkStreamResponse
    suspend fun fetchLyrics(endpoint: EchoRemoteEndpoint, trackId: String): EchoRemoteLyrics?
}

internal class EchoLinkHttpException(message: String, val statusCode: Int? = null) : IOException(message)

internal class OkHttpEchoLinkTransport(
    private val client: OkHttpClient = OkHttpClient.Builder()
        .retryOnConnectionFailure(true)
        // OkHttp defaults to an infinite call timeout; a trickling server could pin the
        // serial status-polling pipeline forever. The SSE client below opts back out.
        .callTimeout(60, TimeUnit.SECONDS)
        .build(),
    private val responseDispatcher: CoroutineDispatcher = Dispatchers.Default,
) : EchoLinkTransport {
    private val bridge = EchoBridgeTransport(::executeJson)
    internal suspend fun fetchBridgeArtwork(url: HttpUrl): JSONObject = executeJson(
        Request.Builder().url(url).header("X-ECHO-Link-Direct", "1")
            .header("X-ECHO-Link-Version", "1").get().build(),
    )
    override suspend fun registerPhoneLibrary(endpoint: EchoRemoteEndpoint, registration: app.echo.android.model.connect.EchoPhoneLibraryRegistration) {
        val body = JSONObject().put("version", 1).put("sessionId", registration.sessionId)
            .put("baseUrl", registration.baseUrl).put("token", registration.token).put("name", registration.name)
        executeJson(Request.Builder().url(endpoint.versionedUrl(1, "phone-library"))
            .authorized(endpoint).post(body.toString().toRequestBody(JsonMediaType)).build())
    }

    override suspend fun unregisterPhoneLibrary(endpoint: EchoRemoteEndpoint, sessionId: String) {
        executeJson(Request.Builder().url(endpoint.versionedUrl(1, "phone-library", sessionId))
            .authorized(endpoint).delete().build())
    }

    private val presenceClient = client.newBuilder()
        .callTimeout(5, TimeUnit.SECONDS)
        .followRedirects(false)
        .retryOnConnectionFailure(false)
        .build()

    override suspend fun updatePhonePresence(endpoint: EchoRemoteEndpoint, track: EchoLinkPhonePresenceTrack?) {
        require(endpoint.token.isNotBlank() && !endpoint.libraryOnly && !endpoint.needsV2PairExchange)
        val metadata = track?.let { JSONObject().put("title", it.title).put("artist", it.artist) }
        val body = JSONObject().put("track", metadata ?: JSONObject.NULL).toString().toRequestBody(JsonMediaType)
        val request = Request.Builder().url(endpoint.versionedUrl(2, "phone-presence"))
            .authorized(endpoint).put(body).build()
        executeText(request, presenceClient)
    }

    // The PC sends idle heartbeats every 15 s. Reuse pools, but allow missed heartbeats.
    private val eventClient = client.newBuilder()
        .readTimeout(45, TimeUnit.SECONDS)
        .callTimeout(0, TimeUnit.SECONDS)
        .followRedirects(false)
        .build()
    override suspend fun personalState(endpoint: EchoRemoteEndpoint) = withContext(responseDispatcher) {
        require(endpoint.token.isNotBlank())
        try {
            EchoPersonalStateCodec.decode(executeJson(Request.Builder().url(endpoint.versionedUrl(1, "personal-state")).authorized(endpoint).get().build()))
        } catch (error: EchoLinkHttpException) {
            if (error.statusCode == 404 || error.statusCode == 501) throw app.echo.android.model.connect.EchoSyncUnsupportedException()
            throw error
        }
    }

    override suspend fun importPersonalState(endpoint: EchoRemoteEndpoint, expectedRevision: String, state: app.echo.android.model.connect.EchoPersonalState) = withContext(responseDispatcher) {
        require(endpoint.token.isNotBlank())
        val body = JSONObject().put("version", 1).put("expectedRevision", expectedRevision).put("state", EchoPersonalStateCodec.encode(state)).toString()
        require(body.toByteArray(Charsets.UTF_8).size <= app.echo.android.model.connect.EchoPersonalStateLimits.MaxBytes)
        val response = executeJson(Request.Builder().url(endpoint.versionedUrl(1, "personal-state")).authorized(endpoint)
            .post(body.toRequestBody(JsonMediaType)).build())
        app.echo.android.model.connect.EchoPersonalStateResult(response.getInt("historyAdded"), response.getInt("bookmarksApplied"), response.getInt("offsetsApplied"), response.getInt("missing"), response.optInt("unsupportedBookmarks", 0))
    }

    override suspend fun syncSnapshot(endpoint: EchoRemoteEndpoint,key: String) = withContext(responseDispatcher) {
        try { executeJson(Request.Builder().url(endpoint.versionedUrl(1,"library","sync2","state") { addQueryParameter("key",key) }).authorized(endpoint).get().build()).syncState() }
        catch (error: EchoLinkHttpException) { if (error.statusCode == 404 || error.statusCode == 501) throw app.echo.android.model.connect.EchoSyncUnsupportedException(); throw error }
    }
    override suspend fun syncReplace(endpoint: EchoRemoteEndpoint,expected: String,desired: app.echo.android.model.connect.EchoSyncState) = withContext(responseDispatcher) {
        val body = JSONObject().put("version",2).put("expectedRevision",expected).put("desired",desired.stateJson())
        val response = executeJson(Request.Builder().url(endpoint.versionedUrl(1,"library","sync2","replace"))
            .authorized(endpoint).post(body.toString().toRequestBody(JsonMediaType)).build())
        app.echo.android.model.connect.EchoSyncApplyResult(response.getInt("matched"),response.getInt("missing"),response.optBoolean("keptExisting"))
    }

    override suspend fun syncCollections(endpoint: EchoRemoteEndpoint) = withContext(responseDispatcher) {
        require(endpoint.token.isNotBlank())
        val json = try {
            executeJson(Request.Builder().url(endpoint.versionedUrl(1, "library", "sync", "collections")).authorized(endpoint).get().build())
        } catch (error: EchoLinkHttpException) {
            if (error.statusCode == 404 || error.statusCode == 501) throw app.echo.android.model.connect.EchoSyncUnsupportedException()
            throw error
        }
        if (json.optInt("version") != 1) throw app.echo.android.model.connect.EchoSyncUnsupportedException()
        val rows = json.getJSONArray("collections")
        require(rows.length() <= 501)
        List(rows.length()) { rows.getJSONObject(it).syncCollection() }
    }

    override suspend fun syncExportBatch(endpoint: EchoRemoteEndpoint, collection: app.echo.android.model.connect.EchoSyncCollection, offset: Int) = withContext(responseDispatcher) {
        val json = executeJson(Request.Builder().url(endpoint.versionedUrl(1, "library", "sync", "tracks") {
            addQueryParameter("key", collection.key); addQueryParameter("offset", offset.coerceAtLeast(0).toString())
        }).authorized(endpoint).get().build())
        app.echo.android.model.connect.EchoSyncBatch(collection, json.syncTracks())
    }

    override suspend fun syncImportBatch(endpoint: EchoRemoteEndpoint, batch: app.echo.android.model.connect.EchoSyncBatch, preview: Boolean) = withContext(responseDispatcher) {
        require(batch.tracks.size <= 200)
        val json = executeJson(Request.Builder().url(endpoint.versionedUrl(1, "library", "sync", "merge"))
            .authorized(endpoint).post(batch.syncJson(preview).toString().toRequestBody(JsonMediaType)).build())
        app.echo.android.model.connect.EchoSyncBatchResult(json.getInt("matched"), json.getInt("skipped"))
    }

    override suspend fun completePairing(endpoint: EchoRemoteEndpoint): EchoRemoteEndpoint = withContext(responseDispatcher) {
        if (!endpoint.needsV2PairExchange) {
            return@withContext endpoint
        }
        val json = executeJson(
            Request.Builder()
                .url(endpoint.versionedUrl(2, "pair"))
                .post(
                    JSONObject()
                        .put("pairingId", endpoint.pairingId)
                        .put("secret", endpoint.pairingSecret)
                        .put("clientName", "ECHO Android")
                        .put("platform", "android")
                        .toString()
                        .toRequestBody(JsonMediaType),
                )
                .build(),
        )
        val accessToken = json.optText("accessToken")
            ?: throw EchoLinkHttpException("PC ECHO did not return an access token")
        return@withContext endpoint.copy(
            token = accessToken,
            pairingId = null,
            pairingSecret = null,
            protocolVersion = EchoProtocolVersion.Current,
            supportsV2Events = true,
        )
    }

    override suspend fun createEventTicket(endpoint: EchoRemoteEndpoint): EchoLinkEventTicket = withContext(responseDispatcher) {
        val json = executeJson(
            Request.Builder()
                .url(endpoint.versionedUrl(2, "events", "ticket"))
                .authorized(endpoint)
                .post(JSONObject().toString().toRequestBody(JsonMediaType))
                .build(),
        )
        val ticket = json.optText("ticket")
            ?: throw EchoLinkHttpException("PC ECHO did not return an event ticket")
        val rawUrl = json.optText("eventsUrl")
        val eventsUrl = if (rawUrl != null) {
            endpoint.resolveEventsUrl(rawUrl) ?: throw EchoLinkHttpException("Invalid PC ECHO event origin", 400)
        } else endpoint.versionedUrl(2, "events") {
            addQueryParameter("ticket", ticket)
        }
        return@withContext EchoLinkEventTicket(ticket = ticket, eventsUrl = eventsUrl)
    }

    override fun subscribeEvents(
        endpoint: EchoRemoteEndpoint,
        ticket: EchoLinkEventTicket,
        onEvent: (EchoRemoteMessage) -> Unit,
        onClosed: (Throwable?) -> Unit,
    ): EchoLinkEventSubscription {
        require(endpoint.resolveEventsUrl(ticket.eventsUrl.toString()) != null) { "Invalid PC ECHO event origin" }
        val request = Request.Builder()
            .url(ticket.eventsUrl)
            .header("Accept", "text/event-stream")
            .authorized(endpoint)
            .get()
            .build()
        val source = EventSources.createFactory(eventClient).newEventSource(
            request,
            object : EventSourceListener() {
                override fun onEvent(
                    eventSource: EventSource,
                    id: String?,
                    type: String?,
                    data: String,
                ) {
                    parseEchoLinkEventData(data, endpoint)?.let(onEvent)
                }

                override fun onClosed(eventSource: EventSource) {
                    onClosed(null)
                }

                override fun onFailure(eventSource: EventSource, t: Throwable?, response: Response?) {
                    val error = response?.takeUnless { it.isSuccessful }?.let {
                        EchoLinkHttpException("PC ECHO events failed (${it.code})", it.code)
                    } ?: t
                    onClosed(error)
                }
            },
        )
        return EchoLinkEventSubscription { source.cancel() }
    }

    override suspend fun fetchStatus(endpoint: EchoRemoteEndpoint): EchoLinkStatusResponse = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.device(endpoint)
        val json = try { executeJson(
            Request.Builder()
                .url(endpoint.url("status"))
                .authorized(endpoint)
                .get()
                .build(),
        ) } catch (error: EchoLinkHttpException) {
            // A missing companion endpoint may be a Bridge. Never downgrade rejected credentials.
            if (error.statusCode == 404 && endpoint.token.isBlank() && !endpoint.needsV2PairExchange)
                return@withContext bridge.device(endpoint)
            throw error
        }
        return@withContext json.toStatusResponse(endpoint).copy(
            supportsPhonePresence = endpoint.token.isNotBlank() &&
                json.optJSONObject("capabilities")?.opt("phonePresence") == true,
        )
    }

    override suspend fun sendCommand(
        endpoint: EchoRemoteEndpoint,
        command: EchoRemoteCommand,
    ): EchoLinkStatusResponse? = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) throw EchoLinkHttpException("library_read_only", 405)
        val action = command.toV2PlaybackAction(endpoint)
        if (action != null) {
            val acknowledgement = executeJson(
                Request.Builder()
                    .url(endpoint.versionedUrl(2, "actions", "playback"))
                    .authorized(endpoint)
                    .post(action.toString().toRequestBody(JsonMediaType))
                    .build(),
            )
            if (!acknowledgement.optBoolean("ok", false)) {
                throw EchoLinkHttpException("PC ECHO did not acknowledge the playback action")
            }
            return@withContext null
        }
        if (!endpoint.supportsCompanionPlaybackControls &&
            (command is EchoRemoteCommand.RemoveQueueItem || command is EchoRemoteCommand.SetPlaybackRate ||
                command is EchoRemoteCommand.SetPlaybackOrder && endpoint.usesGpuiCompanion)) {
            throw EchoLinkHttpException("unsupported_playback_action", 405)
        }
        val json = executeJson(
            Request.Builder()
                .url(endpoint.url("playback", "command"))
                .authorized(endpoint)
                .post(command.toJson().toString().toRequestBody(JsonMediaType))
                .build(),
        )
        return@withContext when {
            json.has("playback") || json.has("state") -> json.toStatusResponse(endpoint)
            else -> null
        }
    }

    override suspend fun fetchPlaybackQueue(endpoint: EchoRemoteEndpoint, page: Int) = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) throw EchoLinkHttpException("library_read_only", 405)
        require(page > 0)
        var supportsEditing = false
        val json = try {
            executeJson(Request.Builder().url(endpoint.versionedUrl(if (endpoint.supportsV2Events) 2 else 1, "queue") {
                addQueryParameter("page", page.toString())
            }).authorized(endpoint).get().build())
        } catch (error: EchoLinkHttpException) {
            // Some PC builds expose the editable companion queue instead. Never retry auth failures.
            if (error.statusCode != 404) throw error
            supportsEditing = true
            executeJson(Request.Builder().url(endpoint.url("playback", "queue") {
                addQueryParameter("page", page.toString()); addQueryParameter("pageSize", "100")
            }).authorized(endpoint).get().build())
        }
        val rows = json.optJSONArray("items") ?: JSONArray()
        val pageSize = json.optInt("pageSize", if (supportsEditing) 100 else if (endpoint.supportsV2Events) 24 else 50)
        require(pageSize in 1..100 && rows.length() <= pageSize && json.optInt("page", page) == page) {
            "PC returned an invalid queue page"
        }
        val offset = Math.multiplyExact(page - 1, pageSize)
        val items = buildList {
            for (index in 0 until rows.length()) rows.optJSONObject(index)?.toRemoteTrack(endpoint)?.let {
                add(it.copy(queueIndex = it.queueIndex ?: offset + index))
            }
        }
        val gpuiQueueActions = (endpoint.supportsV2Events && endpoint.usesGpuiCompanion ||
            endpoint.supportsCompanionPlaybackControls) && !supportsEditing
        app.echo.android.model.connect.EchoRemoteQueueState(items = items,
            totalCount = json.optInt("totalCount", json.optInt("total", items.size)).coerceAtLeast(items.size),
            revision = json.optLong("revision", -1).takeIf { it >= 0 }, currentQueueId = json.optText("currentQueueId"),
            offset = offset, pageSize = pageSize, supportsEditing = supportsEditing || endpoint.supportsCompanionPlaybackControls,
            supportsPlayingItems = supportsEditing || gpuiQueueActions, supportsRemovingItems = gpuiQueueActions)
    }

    override suspend fun fetchTracks(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkTrackPage = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.tracks(endpoint, query, page)
        val json = executeJson(
            Request.Builder()
                .url(echoLinkLibraryTracksUrl(endpoint, query, page, pageSize))
                .authorized(endpoint)
                .get()
                .build(),
        )
        val items = json.optJSONArray("tracks") ?: json.optJSONArray("items") ?: JSONArray()
        val tracks = buildList {
            for (index in 0 until items.length()) {
                items.optJSONObject(index)?.toRemoteTrack(endpoint)?.let(::add)
            }
        }
        val totalCount = json.optInt("totalCount", json.optInt("total", tracks.size))
        return@withContext EchoLinkTrackPage(tracks = tracks, totalCount = totalCount)
    }

    override suspend fun fetchPlaylists(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkPlaylistPage = withContext(responseDispatcher) {
        val safePageSize = pageSize.coerceIn(1, 500)
        var currentPage = page.coerceAtLeast(1)
        var result: EchoLinkPlaylistPage
        do {
            check(currentPage <= EchoLinkMaxLibraryPages) { "PC playlists exceed the supported page limit" }
            result = if (endpoint.libraryOnly) bridge.playlists(endpoint, query, currentPage)
                else fetchPcPlaylistPage(endpoint, query, currentPage, safePageSize)
            currentPage = result.nextPage
        } while (result.playlists.isEmpty() && currentPage != 0)
        result
    }

    private suspend fun fetchPcPlaylistPage(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkPlaylistPage {
        val json = executeJson(
            Request.Builder()
                .url(
                    endpoint.url("library", "playlists") {
                        addQueryParameter("page", page.toString())
                        addQueryParameter("pageSize", pageSize.toString())
                        query.trim().takeIf { it.isNotEmpty() }?.let { addQueryParameter("q", it) }
                    },
                )
                .authorized(endpoint)
                .get()
                .build(),
        )
        val items = json.optJSONArray("playlists") ?: json.optJSONArray("items") ?: JSONArray()
        return items.localPlaylistPage(page, pageSize, json.optInt("totalCount", json.optInt("total", items.length()))) {
            it.toRemotePlaylist(endpoint)
        }
    }

    override suspend fun fetchPlaylistTracks(
        endpoint: EchoRemoteEndpoint,
        playlistId: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkTrackPage = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.tracks(endpoint, "", page, "playlist", playlistId)
        val json = executeJson(
            Request.Builder()
                .url(echoLinkPlaylistTracksUrl(endpoint, playlistId, pageSize, page))
                .authorized(endpoint)
                .get()
                .build(),
        )
        return@withContext json.toTrackPage(endpoint)
    }

    override suspend fun fetchLikedTracks(endpoint: EchoRemoteEndpoint, page: Int): EchoLinkTrackPage =
        withContext(responseDispatcher) { bridge.likedTracks(endpoint, page) }

    override suspend fun fetchAlbums(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkAlbumPage = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.albums(endpoint, query, page)
        val json = executeJson(
            Request.Builder()
                .url(echoLinkLibraryAlbumsUrl(endpoint, query, page, pageSize))
                .authorized(endpoint)
                .get()
                .build(),
        )
        val items = json.optJSONArray("albums") ?: json.optJSONArray("items") ?: JSONArray()
        val albums = buildList {
            for (index in 0 until items.length()) {
                items.optJSONObject(index)?.toRemoteAlbum(endpoint)?.let(::add)
            }
        }
        return@withContext EchoLinkAlbumPage(
            albums = albums,
            totalCount = json.optInt("totalCount", json.optInt("total", albums.size)),
        )
    }

    override suspend fun fetchAlbumTracks(
        endpoint: EchoRemoteEndpoint,
        albumId: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkTrackPage = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.tracks(endpoint, "", page, "album", albumId)
        val json = executeJson(
            Request.Builder()
                .url(echoLinkAlbumTracksUrl(endpoint, albumId, page, pageSize))
                .authorized(endpoint)
                .get()
                .build(),
        )
        return@withContext json.toTrackPage(endpoint)
    }

    override suspend fun fetchFolders(
        endpoint: EchoRemoteEndpoint,
        path: String,
    ): EchoLinkFolderPage = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.folders(endpoint, path)
        val json = executeJson(
            Request.Builder()
                .url(echoLinkFoldersUrl(endpoint, path))
                .authorized(endpoint)
                .get()
                .build(),
        )
        return@withContext json.toFolderPage(endpoint, path)
    }

    override suspend fun fetchFolderPage(endpoint: EchoRemoteEndpoint, path: String, page: Int, query: String,
        sort: app.echo.android.model.library.FolderSortMode): EchoLinkFolderPage =
        withContext(responseDispatcher) {
            try {
                bridge.folders(endpoint, path, page, query, sort)
            } catch (failure: EchoLinkHttpException) {
                if (endpoint.libraryOnly || failure.statusCode != 404 || page != 1 ||
                    path.startsWith("root:") || path.startsWith("node:")) throw failure
                fetchFolders(endpoint, path.trim().trim('/'))
            }
        }

    override suspend fun resolveStream(
        endpoint: EchoRemoteEndpoint,
        trackId: String,
    ): EchoLinkStreamResponse = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.stream(endpoint, trackId)
        val json = executeJson(
            Request.Builder()
                .url(endpoint.url("library", "tracks", trackId, "stream"))
                .authorized(endpoint)
                .post(JSONObject().put("target", "phone").put("sourceRange", 1).toString().toRequestBody(JsonMediaType))
                .build(),
        )
        return@withContext json.toStreamResponse(endpoint)
    }

    // Older PCs only serve the legacy /lyrics/{id} route; remember which route answered so
    // they are not asked twice per track forever.
    @Volatile private var legacyLyricsEndpoint: String? = null

    override suspend fun fetchLyrics(
        endpoint: EchoRemoteEndpoint,
        trackId: String,
    ): EchoRemoteLyrics? = withContext(responseDispatcher) {
        if (endpoint.libraryOnly) return@withContext bridge.lyrics(endpoint, trackId)
        if (endpoint.usesGpuiCompanion) {
            try {
                return@withContext bridge.lyrics(endpoint, trackId)
            } catch (error: EchoLinkHttpException) {
                // Oversized structured lyrics can still fit the companion's LRC response.
                if (error.statusCode != 404 && error.statusCode != 413) throw error
            }
        }
        val requests = listOf(
            Request.Builder()
                .url(endpoint.url("library", "tracks", trackId, "lyrics"))
                .authorized(endpoint)
                .get()
                .build(),
            Request.Builder()
                .url(endpoint.url("lyrics", trackId))
                .authorized(endpoint)
                .get()
                .build(),
        )
        val identity = EchoLinkRequestPolicy.endpointIdentity(endpoint)
        val attempts = if (legacyLyricsEndpoint == identity) requests.reversed() else requests
        attempts.forEach { request ->
            runCatching { executeText(request).toRemoteLyrics() }
                .getOrElse { if (it is CancellationException) throw it else null }
                ?.takeIf { it.rawText.isNotBlank() }
                ?.let {
                    legacyLyricsEndpoint = if (request === requests[1]) identity else null
                    return@withContext it
                }
        }
        return@withContext null
    }

    private suspend fun executeJson(request: Request): JSONObject = withContext(responseDispatcher) {
        val body = executeText(request)
        if (body.isBlank()) JSONObject() else JSONObject(body)
    }

    private suspend fun executeText(
        request: Request,
        httpClient: OkHttpClient = client,
    ): String = suspendCancellableCoroutine { continuation ->
        val call = httpClient.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                continuation.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                val result = runCatching {
                    response.use {
                        val personal = request.url.encodedPath.endsWith("/personal-state")
                        val limit = when {
                            personal -> app.echo.android.model.connect.EchoPersonalStateLimits.MaxBytes.toLong()
                            request.url.encodedPath == "/echo-link/v2/phone-presence" -> 1_024L
                            request.url.encodedPath.startsWith("/echo-link/peer/v1/") -> PeerResponseLimitBytes
                            else -> MaxResponseBytes
                        }
                        // Read every body through the cap: a mistyped or hostile endpoint must
                        // not be able to OOM the app before the per-endpoint size checks run.
                        val source = it.body?.source()
                        source?.request(limit + 1)
                        if (source != null && source.buffer.size > limit)
                            throw EchoLinkHttpException("response_too_large", 413)
                        val body = source?.readUtf8().orEmpty()
                        if (!it.isSuccessful) {
                            throw EchoLinkHttpException(echoLinkErrorUserMessage(it.code, body), it.code)
                        }
                        body
                    }
                }
                result.fold(continuation::resume, continuation::resumeWithException)
            }
        })
    }

    private fun EchoRemoteEndpoint.url(
        vararg segments: String,
        configure: HttpUrl.Builder.() -> Unit = {},
    ): HttpUrl = versionedUrl(protocolVersion.number, *segments, configure = configure)

    private fun EchoRemoteEndpoint.versionedUrl(
        version: Int,
        vararg segments: String,
        configure: HttpUrl.Builder.() -> Unit = {},
    ): HttpUrl {
        val builder = HttpUrl.Builder()
            .scheme(scheme)
            .host(host)
            .port(port)
        builder.addPathSegment("echo-link")
        builder.addPathSegment("v${version.coerceAtLeast(1)}")
        segments.forEach(builder::addPathSegment)
        builder.configure()
        return builder.build()
    }

    private fun Request.Builder.authorized(endpoint: EchoRemoteEndpoint): Request.Builder =
        apply {
            if (endpoint.token.isBlank()) {
                header("X-ECHO-Link-Direct", "1")
            } else {
                header("Authorization", "Bearer ${endpoint.token}")
            }
        }.header("X-ECHO-Link-Version", endpoint.protocolVersion.number.toString())

    private companion object {
        val JsonMediaType = "application/json; charset=utf-8".toMediaType()

        /** Peer (phone-served) JSON stays tight; general PC pages are 500 rows, so this leaves ample headroom. */
        const val PeerResponseLimitBytes = 512L * 1024L
        const val MaxResponseBytes = 32L * 1024L * 1024L
    }
}

private fun JSONObject.toStatusResponse(endpoint: EchoRemoteEndpoint): EchoLinkStatusResponse {
    val device = optJSONObject("device")
    val playbackJson = optJSONObject("playback") ?: this
    val capabilities = optJSONObject("capabilities")
    // GPUI v1 exposes its v2 playback projection together with companion capabilities.
    val gpui = capabilities?.optBoolean("queueOccurrences") == true &&
        playbackJson.has("playlistRevision") && playbackJson.has("playbackRate") && playbackJson.has("playbackId")
    return EchoLinkStatusResponse(
        deviceName = device?.optText("name") ?: optText("deviceName"),
        playback = playbackJson.toPlaybackSnapshot(endpoint).copy(
            supportsSourceRanges = capabilities?.optBoolean("sourceRanges", false) == true,
            supportsAtomicPhoneQueue = gpui || playbackJson.optBoolean("supportsAtomicPhoneQueue"),
        ),
        usesGpuiCompanion = gpui,
        supportsCompanionPlaybackControls = capabilities?.optBoolean("companionPlaybackControls") == true,
    )
}

internal fun JSONObject.toStreamResponse(endpoint: EchoRemoteEndpoint): EchoLinkStreamResponse {
    val streamUrl = optText("streamUrl")
        ?: optText("url")
        ?: throw EchoLinkHttpException("PC ECHO did not return a stream URL")
    return EchoLinkStreamResponse(
        streamUrl = streamUrl,
        track = optJSONObject("track")?.toRemoteTrack(endpoint),
        expiresAtEpochMs = optLong("expiresAtEpochMs").takeIf { it > 0L },
        sourceRange = sourceRange(),
    )
}

internal fun echoLinkErrorUserMessage(statusCode: Int, body: String): String {
    val parsed = body.trim().takeIf { it.startsWith("{") }?.let { json ->
        runCatching { JSONObject(json) }.getOrNull()
    }
    val nestedError = parsed?.optJSONObject("error")
    val message = nestedError?.optText("message") ?: nestedError?.optText("code")
        ?: parsed?.optText("message") ?: parsed?.optText("error") ?: parsed?.optText("code")
    if (!message.isNullOrBlank()) return message
    return "PC ECHO request failed ($statusCode): ${body.take(180).ifBlank { "error" }}"
}

internal fun JSONObject.toRemoteTrack(endpoint: EchoRemoteEndpoint): EchoRemoteTrack? {
    val title = optText("title") ?: return null
    return EchoRemoteTrack(
        id = optText("id") ?: optText("trackId"),
        title = title,
        artist = optText("artist") ?: "Unknown Artist",
        album = optText("album"),
        artworkUrl = optArtworkUrl()?.toAbsoluteEchoLinkUrl(endpoint),
        durationMs = optDurationMs(),
        sourceLabel = optText("sourceLabel") ?: optText("source"),
        canPlayOnPhone = optBoolean("canPlayOnPhone", true),
        queueId = optText("queueId"),
        queueIndex = optInt("queueIndex", -1).takeIf { it >= 0 },
        sourceRange = sourceRange(),
    )
}

private fun JSONObject.toRemoteAlbum(endpoint: EchoRemoteEndpoint): EchoRemoteAlbum? {
    val id = optText("id") ?: optText("albumId") ?: optText("key") ?: return null
    val title = optText("title") ?: optText("name") ?: optText("album") ?: return null
    val tracksArray = optJSONArray("tracks") ?: optJSONArray("items")
    val tracks = buildList {
        if (tracksArray != null) {
            for (index in 0 until tracksArray.length()) {
                tracksArray.optJSONObject(index)?.toRemoteTrack(endpoint)?.let(::add)
            }
        }
    }
    val artist = optText("albumArtist") ?: optText("artist") ?: tracks.firstOrNull()?.artist.orEmpty()
    return EchoRemoteAlbum(
        id = id,
        title = title,
        artist = artist.ifBlank { "Unknown Artist" },
        albumArtist = optText("albumArtist") ?: optText("artist"),
        artworkUrl = optArtworkUrl()?.toAbsoluteEchoLinkUrl(endpoint)
            ?: tracks.firstNotNullOfOrNull { it.artworkUrl },
        trackCount = optInt("trackCount", optInt("songCount", tracks.size)).coerceAtLeast(tracks.size),
        durationMs = optDurationMs().takeIf { it > 0L } ?: tracks.sumOf { it.durationMs.coerceAtLeast(0L) },
        year = optInt("year", 0).takeIf { it > 0 },
        tracks = tracks,
    )
}

private fun JSONObject.toRemoteFolder(endpoint: EchoRemoteEndpoint): EchoRemoteFolder? {
    val path = optText("path") ?: optText("id") ?: optText("folder") ?: return null
    val name = optText("name") ?: optText("title") ?: path.substringAfterLast('/').ifBlank { path }
    return EchoRemoteFolder(
        path = path,
        name = name,
        trackCount = optInt("trackCount", optInt("songCount", 0)),
        childFolderCount = optInt("childFolderCount", optInt("folderCount", optInt("childCount", 0))),
        artworkUrl = optArtworkUrl()?.toAbsoluteEchoLinkUrl(endpoint),
    )
}

private fun JSONObject.toFolderPage(endpoint: EchoRemoteEndpoint, requestedPath: String): EchoLinkFolderPage {
    val folderItems = optJSONArray("folders") ?: optJSONArray("children")
    val folders = buildList {
        if (folderItems != null) {
            for (index in 0 until folderItems.length()) {
                val child = folderItems.optJSONObject(index) ?: continue
                val type = child.optText("type")?.lowercase()
                if (type != null && type != "folder" && type != "directory") continue
                child.toRemoteFolder(endpoint)?.let(::add)
            }
        }
    }
    val trackItems = optJSONArray("tracks") ?: optJSONArray("files")
    val tracks = buildList {
        if (trackItems != null) {
            for (index in 0 until trackItems.length()) {
                trackItems.optJSONObject(index)?.toRemoteTrack(endpoint)?.let(::add)
            }
        }
        val mixed = optJSONArray("items")
        if (mixed != null && trackItems == null) {
            for (index in 0 until mixed.length()) {
                val item = mixed.optJSONObject(index) ?: continue
                val type = item.optText("type")?.lowercase()
                if (type == "folder" || type == "directory") {
                    continue
                }
                item.toRemoteTrack(endpoint)?.let(::add)
            }
        }
    }
    val mixedFolders = optJSONArray("items")
    val extraFolders = buildList {
        if (folderItems == null && mixedFolders != null) {
            for (index in 0 until mixedFolders.length()) {
                val item = mixedFolders.optJSONObject(index) ?: continue
                val type = item.optText("type")?.lowercase()
                if (type == "folder" || type == "directory") {
                    item.toRemoteFolder(endpoint)?.let(::add)
                }
            }
        }
    }
    return EchoLinkFolderPage(
        path = optText("path") ?: requestedPath,
        folders = folders.ifEmpty { extraFolders },
        tracks = tracks,
    )
}

private fun JSONObject.toRemotePlaylist(endpoint: EchoRemoteEndpoint): EchoRemotePlaylist? {
    val id = optText("id") ?: optText("playlistId") ?: optText("key") ?: return null
    val name = optText("name") ?: optText("title") ?: "PC ECHO Playlist"
    val tracksArray = optJSONArray("tracks") ?: optJSONArray("items")
    val tracks = buildList {
        if (tracksArray != null) {
            for (index in 0 until tracksArray.length()) {
                tracksArray.optJSONObject(index)?.toRemoteTrack(endpoint)?.let(::add)
            }
        }
    }
    return EchoRemotePlaylist(
        id = id,
        name = name,
        artworkUrl = optArtworkUrl()?.toAbsoluteEchoLinkUrl(endpoint)?.playlistArtworkOrNull()
            ?: tracks.firstNotNullOfOrNull { it.artworkUrl?.playlistArtworkOrNull() },
        trackCount = optInt("trackCount", optInt("songCount", tracks.size)).coerceAtLeast(tracks.size),
        sourceLabel = "local",
        tracks = tracks,
    )
}

private fun JSONObject.toTrackPage(endpoint: EchoRemoteEndpoint): EchoLinkTrackPage {
    val items = optJSONArray("tracks") ?: optJSONArray("items") ?: JSONArray()
    val tracks = buildList {
        for (index in 0 until items.length()) {
            items.optJSONObject(index)?.toRemoteTrack(endpoint)?.let(::add)
        }
    }
    val totalCount = optInt("totalCount", optInt("total", tracks.size))
    return EchoLinkTrackPage(tracks = tracks, totalCount = totalCount)
}

internal fun echoLinkLyricsRawText(json: JSONObject): String? {
    val synced = json.optText("syncedLyrics")
        ?: json.optJSONObject("yrc")?.optText("lyric")
        ?: json.optJSONObject("lrc")?.optText("lyric")
    if (!synced.isNullOrBlank()) return synced
    return json.optText("lyrics")
        ?: json.optText("lyric")
        ?: json.optText("rawText")
        ?: json.optText("text")
        ?: json.optText("plainLyrics")
        ?: json.optJSONObject("tlyric")?.optText("lyric")
}

private fun String.toRemoteLyrics(): EchoRemoteLyrics? {
    val raw = trim().takeIf { it.isNotBlank() } ?: return null
    if (!raw.startsWith("{")) {
        return EchoRemoteLyrics(rawText = raw, sourceLabel = "PC ECHO")
    }
    return runCatching {
        val json = JSONObject(raw)
        val text = echoLinkLyricsRawText(json)
        text?.let {
            EchoRemoteLyrics(
                rawText = it,
                sourceLabel = json.optText("sourceLabel")
                    ?: json.optText("source")
                    ?: json.optText("provider")
                    ?: "PC ECHO",
            )
        }
    }.getOrNull()
}

private fun String.toAbsoluteEchoLinkUrl(endpoint: EchoRemoteEndpoint): String {
    val raw = trim()
    if (raw.startsWith("http://") || raw.startsWith("https://") || raw.startsWith("content://") || raw.startsWith("file://")) {
        return raw
    }
    if (raw.startsWith("//")) {
        return "${endpoint.scheme}:$raw"
    }
    val base = HttpUrl.Builder()
        .scheme(endpoint.scheme)
        .host(endpoint.host)
        .port(endpoint.port)
        .addPathSegment("")
        .build()
    return base.resolve(raw)?.toString() ?: raw
}

internal fun String?.toPlaybackState(): EchoRemotePlaybackState =
    when (this?.lowercase()) {
        "playing" -> EchoRemotePlaybackState.Playing
        "paused" -> EchoRemotePlaybackState.Paused
        "stopped" -> EchoRemotePlaybackState.Stopped
        "loading", "buffering", "seeking" -> EchoRemotePlaybackState.Loading
        "error" -> EchoRemotePlaybackState.Error
        else -> EchoRemotePlaybackState.Idle
    }

internal fun JSONObject.optDurationMs(): Long {
    val durationMs = optLong("durationMs", -1L)
    if (durationMs >= 0L) return durationMs
    val durationSeconds = optDouble("durationSeconds", -1.0)
    return if (durationSeconds >= 0.0) (durationSeconds * 1000.0).toLong() else 0L
}

internal fun JSONObject.optText(name: String): String? =
    optString(name, "").trim().takeIf { it.isNotEmpty() && it != "null" }
