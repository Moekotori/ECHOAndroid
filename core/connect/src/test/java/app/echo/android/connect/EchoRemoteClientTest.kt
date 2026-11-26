package app.echo.android.connect

import app.echo.android.model.connect.EchoRemoteAlbum
import app.echo.android.model.connect.EchoRemoteCommand
import app.echo.android.model.connect.EchoRemoteConnectionState
import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.connect.EchoRemoteFolder
import app.echo.android.model.connect.EchoRemoteLyrics
import app.echo.android.model.connect.EchoRemotePlaybackSnapshot
import app.echo.android.model.connect.EchoRemotePlaylist
import app.echo.android.model.connect.EchoRemoteStreamItem
import app.echo.android.model.connect.EchoRemoteTrack
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.playback.EchoLinkPlaybackUri
import app.echo.android.model.settings.EchoLibraryCategory
import java.util.Locale
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class EchoRemoteClientTest {
    @Test
    fun searchCanReadPastFirstPageWithoutChangingBrowserOrPlayback() = runBlocking {
        val transport = FakeEchoLinkTransport(libraryPageSize = 30, libraryTotalCount = 65)
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            delay(20)
            val before = client.library.value
            val first = client.searchTracksPage("song", 1, 30)
            val second = client.searchTracksPage("song", 2, 30)
            val last = client.searchTracksPage("song", 3, 30)
            assertEquals("track-0", first.first.first().id)
            assertEquals("track-30", second.first.first().id)
            assertEquals(5, last.first.size)
            assertEquals(65, last.second)
            assertEquals(before, client.library.value)
            assertTrue(transport.commands.isEmpty())
            assertEquals(0, transport.streamCalls)
        } finally { client.disconnect() }
    }
    private lateinit var originalLocale: Locale

    @Before
    fun pinEnglishLocale() {
        originalLocale = Locale.getDefault()
        Locale.setDefault(Locale.ENGLISH)
    }

    @After
    fun restoreLocale() {
        Locale.setDefault(originalLocale)
    }

    private val endpoint = EchoRemoteEndpoint(
        id = "192.168.1.20:26789",
        name = "PC ECHO",
        host = "192.168.1.20",
        port = 26789,
        token = "abcdefghijklmnop",
    )

    @Test
    fun phoneLibraryFailuresDistinguishAuthorizationCompatibilityAndNetwork() = runBlocking {
        val client = EchoRemoteClient(this, FakeEchoLinkTransport())
        for (code in listOf(401, 403)) {
            assertEquals("auth_error", client.phoneLibraryFailureStatus(EchoLinkHttpException("rejected", code)))
        }
        for (code in listOf(404, 405, 501)) {
            assertEquals("unsupported", client.phoneLibraryFailureStatus(EchoLinkHttpException("unsupported", code)))
        }
        assertEquals("network_error", client.phoneLibraryFailureStatus(java.net.SocketTimeoutException()))
        assertEquals("error", client.phoneLibraryFailureStatus(EchoLinkHttpException("server_failed", 500)))
    }

    @Test
    fun failedSelectedTrackDoesNotPlayAnotherTrackOrPublishLyrics() = runBlocking {
        val transport = FakeEchoLinkTransport(failedStreamIds = setOf("selected"))
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        var played = false
        var lyrics = false
        client.playTracksOnPhone(listOf(remoteTrack("other"), remoteTrack("selected")), 1,
            onQueueReady = { _, _ -> played = true }, onLyricsReady = { _, _ -> lyrics = true })
        delay(20)
        assertFalse(played)
        assertFalse(lyrics)
        assertEquals(1, transport.streamCalls)
        assertTrue(client.library.value.error != null)
        client.disconnect()
    }

    @Test
    fun lockedVolumeDoesNotSendCommandsOrBlockPlaybackAndCanUnlock() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        client.setForeground(false)
        try {
            client.connect(endpoint, false)
            delay(20)
            val locked = client.status.value.playback.copy(
                volumeControlEnabled = false,
                volumeLockedReason = "fixed_volume",
            )
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(locked))
            client.send(EchoRemoteCommand.SetVolume(0.5f))
            client.send(EchoRemoteCommand.PlayPause)
            delay(20)
            assertEquals(listOf(EchoRemoteCommand.PlayPause), transport.commands)
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(
                locked.copy(volumeControlEnabled = true, volumeLockedReason = null),
            ))
            client.send(EchoRemoteCommand.SetVolume(0.5f))
            delay(20)
            assertEquals(EchoRemoteCommand.SetVolume(0.5f), transport.commands.last())
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun selectedTrackStartsWithoutResolvingTheRestOfTheQueue() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            val ready = CompletableDeferred<Pair<List<EchoTrack>, Int>>()
            client.playTracksOnPhone((0..599).map { remoteTrack("$it") }, 300,
                onQueueReady = { queue, index -> ready.complete(queue to index) })
            val (queue, start) = withTimeout(2_000) { ready.await() }
            assertEquals(300, start)
            assertEquals(600, queue.size)
            assertEquals(1, transport.streamCalls)
            assertTrue(queue[0].uri.startsWith("echo-link://track/"))
            assertTrue(queue[300].uri.startsWith("http://"))
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun freshStreamCacheSkipsASecondTransportCall() = runBlocking {
        val transport = FakeEchoLinkTransport(
            streamExpiresAtEpochMs = System.currentTimeMillis() + 60_000L,
        )
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        val first = client.resolvePhoneStreamUrl("track-1")
        val second = client.resolvePhoneStreamUrl("track-1")
        assertEquals(first, second)
        assertEquals(1, transport.streamCalls)
        client.disconnect()
    }

    @Test
    fun startingAGpuiTrackRequestsANewGrantEvenWhileTheOldGrantHasNotExpired() = runBlocking {
        val transport = FakeEchoLinkTransport(streamExpiresAtEpochMs = System.currentTimeMillis() + 60_000L)
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint.copy(usesGpuiCompanion = true), false)
            delay(20)
            val cached = client.resolvePhoneStreamUrl("track-1")
            val selected = CompletableDeferred<String>()
            client.playTracksOnPhone(listOf(remoteTrack("track-1")), 0,
                onQueueReady = { tracks, index -> selected.complete(tracks[index].uri) })
            val fresh = kotlinx.coroutines.withTimeout(2_000) { selected.await() }
            assertTrue(cached != fresh)
            assertEquals(2, transport.streamCalls)
        } finally { client.disconnect() }
    }

    @Test
    fun retryDoesNotReuseTheRejectedStreamBeforeItsExpiry() = runBlocking {
        val transport = FakeEchoLinkTransport(streamExpiresAtEpochMs = System.currentTimeMillis() + 60_000L)
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            delay(20)
            val first = client.resolvePhoneStreamUrl("track-1")
            val retry = client.resolvePhoneStreamUrl("track-1", previousStreamUrl = first)
            assertTrue(!retry.isNullOrBlank())
            assertTrue(first != retry)
            assertEquals(retry, client.resolvePhoneStreamUrl("track-1"))
            assertEquals(2, transport.streamCalls)
        } finally { client.disconnect() }
    }

    @Test
    fun disconnectedResolveCannotReturnOrRepopulateAnOldStream() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(streamBlocker = blocker,
            streamExpiresAtEpochMs = System.currentTimeMillis() + 60_000L)
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            delay(20)
            val pending = async {
                client.resolvePhoneStreamUrl("track-1")
            }
            delay(20)
            client.disconnect()
            client.connect(endpoint, false)
            delay(20)
            blocker.complete(Unit)
            assertNull(pending.await())
            assertTrue(!client.resolvePhoneStreamUrl("track-1").isNullOrBlank())
            assertEquals(2, transport.streamCalls)
        } finally { client.disconnect() }
    }

    @Test
    fun missingExpiryDoesNotCacheStreamUrls() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        assertTrue(!client.resolvePhoneStreamUrl("track-1").isNullOrBlank())
        assertTrue(!client.resolvePhoneStreamUrl("track-1").isNullOrBlank())
        assertEquals(2, transport.streamCalls)
        client.disconnect()
    }

    @Test
    fun expiredStreamCacheRefetches() = runBlocking {
        val transport = FakeEchoLinkTransport(streamExpiresAtEpochMs = 1L)
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        client.resolvePhoneStreamUrl("track-1")
        client.resolvePhoneStreamUrl("track-1")
        assertEquals(2, transport.streamCalls)
        client.disconnect()
    }

    @Test
    fun disconnectClearsStreamCache() = runBlocking {
        val transport = FakeEchoLinkTransport(
            streamExpiresAtEpochMs = System.currentTimeMillis() + 60_000L,
        )
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        client.resolvePhoneStreamUrl("track-1")
        client.disconnect()
        client.connect(endpoint, false)
        delay(20)
        client.resolvePhoneStreamUrl("track-1")
        assertEquals(2, transport.streamCalls)
        client.disconnect()
    }

    @Test
    fun replacingPhonePlaybackCancelsOldStreamRequest() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(streamBlocker = blocker)
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        var played = ""
        client.playTrackOnPhone(remoteTrack("old"), { played = it.id })
        delay(10)
        client.playTrackOnPhone(remoteTrack("new"), { played = it.id })
        delay(10)
        assertEquals(1, transport.cancelledStreams)
        blocker.complete(Unit)
        delay(20)
        assertEquals("new", EchoLinkPlaybackUri.trackIdFromMediaId(played.orEmpty()))
        client.disconnect()
    }

    @Test
    fun playlistLoadsAllPagesAndRefreshInvalidatesSameSizeCache() = runBlocking {
        val tracks = (0..600).map { remoteTrack("$it") }.toMutableList()
        val transport = FakeEchoLinkTransport(playlistTracks = mapOf("pl" to tracks))
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, false)
        delay(20)
        val playlist = EchoRemotePlaylist(id = "pl", name = "Playlist", trackCount = 601)
        client.refreshPlaylistTracks(playlist)
        delay(20)
        assertEquals(601, client.library.value.playlistTracks["pl"]?.size)
        assertEquals(2, transport.playlistTrackCalls)
        tracks[0] = remoteTrack("replacement")
        client.refreshLibrary()
        delay(20)
        client.refreshPlaylistTracks(playlist)
        delay(20)
        assertEquals("replacement", client.library.value.playlistTracks["pl"]?.first()?.id)
        client.disconnect()
    }

    @Test
    fun backgroundStopsStatusPollingUntilVisible() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, statusPollIntervalMs = 5_000)
        client.connect(endpoint, false)
        delay(20)
        client.setForeground(false)
        val calls = transport.statusCalls
        delay(25)
        assertEquals(calls, transport.statusCalls)
        client.setForeground(true)
        delay(20)
        assertTrue(transport.statusCalls > calls)
        client.disconnect()
    }

    @Test
    fun rejectedAuthorizationStopsRetries() = runBlocking {
        val transport = FakeEchoLinkTransport(statusError = EchoLinkHttpException("revoked", 401))
        val client = EchoRemoteClient(this, transport, statusPollIntervalMs = 5)
        client.connect(endpoint, false)
        delay(30)
        assertEquals(1, transport.statusCalls)
        assertEquals(EchoRemoteConnectionState.Error, client.status.value.connectionState)
        client.setForeground(true)
        delay(15)
        assertEquals(1, transport.statusCalls)
        client.disconnect()
    }

    @Test
    fun playlistListDoesNotBlockFirstTracksAndSwitchingPcClearsOldLibrary() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(libraryTotalCount = 2, playlistListBlocker = blocker)
        val client = EchoRemoteClient(this, transport)
        client.connect(endpoint, true)
        delay(30)
        assertEquals(2, client.library.value.tracks.size)
        assertFalse(client.library.value.isLoading)
        client.connect(endpoint.copy(id = "other", host = "192.168.1.21"), false)
        assertTrue(client.library.value.tracks.isEmpty())
        delay(20)
        blocker.complete(Unit)
        client.disconnect()
    }

    @Test
    fun visibleCollectionStartsBeforeOffscreenRequestsAndCanChangeWhileLoading() = runBlocking {
        val songs = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            libraryTotalCount = 1,
            trackPageBlockers = mapOf(1 to songs),
            albums = listOf(EchoRemoteAlbum(id = "album", title = "Album", artist = "Artist", trackCount = 1)),
        )
        val client = EchoRemoteClient(this, transport)
        try {
            withTimeout(2_000) {
                client.connect(endpoint)
                transport.firstLibraryTrackRequest.await()
                assertEquals(1, transport.libraryTrackCalls)
                assertEquals(0, transport.libraryAlbumCalls)
                assertEquals(0, transport.libraryPlaylistCalls)

                client.prioritizeLibraryCategory(EchoLibraryCategory.Albums)
                val albumsFirst = client.library.first { it.albums.isNotEmpty() }
                assertTrue(albumsFirst.tracks.isEmpty())
                songs.complete(Unit)
                client.library.first { it.tracks.isNotEmpty() }
                transport.firstLibraryPlaylistRequest.await()
                assertEquals(1, transport.libraryAlbumCalls)
                assertEquals(1, transport.libraryPlaylistCalls)
            }
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun clearingSearchRestoresTheFirstBrowsePageBeforeTheRequestCompletes() = runBlocking {
        val transport = FakeEchoLinkTransport(libraryTotalCount = 105, emptyRemoteQueries = setOf("测试"))
        val client = EchoRemoteClient(this, transport)
        try {
            withTimeout(2_000) {
                client.connect(endpoint)
                val initial = client.library.first { it.tracks.isNotEmpty() }
                client.refreshLibrary("测试")
                client.library.first { it.query == "测试" && !it.isLoading }
                assertTrue(client.library.value.tracks.isEmpty())

                client.refreshLibrary("")
                val cached = client.library.value
                assertTrue(cached.isLoading)
                assertEquals(initial.tracks, cached.tracks)
                assertEquals(initial.totalCount, cached.totalCount)
                client.library.first { !it.isLoading }
                assertEquals(3, transport.libraryTrackCalls)
            }
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun firstFailedConnectIsRetriedUntilStatusSucceeds() = runBlocking {
        val transport = FakeEchoLinkTransport(failStatusTimes = 1)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(50)
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        assertTrue(transport.statusCalls >= 2)
        client.disconnect()
    }

    @Test
    fun disconnectInvalidatesAnInFlightConnect() = runBlocking {
        val pairingBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(pairingBlocker = pairingBlocker)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)

        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(10)
        client.disconnect()
        pairingBlocker.complete(Unit)
        delay(20)

        assertEquals(EchoRemoteConnectionState.Disconnected, client.status.value.connectionState)
        assertNull(client.status.value.endpoint)
    }

    @Test
    fun cancelledLibraryRefreshCannotOverwriteTheNewQuery() = runBlocking {
        val oldQueryBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            libraryTotalCount = 1,
            trackBlockers = mapOf("old" to oldQueryBlocker),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)

        client.refreshLibrary("old")
        delay(10)
        client.refreshLibrary("new")
        delay(20)

        assertEquals("new", client.library.value.query)
        assertEquals("new", client.library.value.trackResultQuery)
        assertEquals(false, client.library.value.isLoading)
        assertNull(client.library.value.error)
        client.disconnect()
    }

    @Test
    fun statusPollingWaitsForThePreviousRequest() = runBlocking {
        val transport = FakeEchoLinkTransport(statusDelayAfterFirstMs = 30)
        val client = EchoRemoteClient(
            scope = this,
            transport = transport,
            connectRetryDelayMs = 0,
            statusPollIntervalMs = 5,
        )

        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(100)

        assertTrue(transport.statusCalls >= 3)
        assertEquals(1, transport.maxConcurrentStatusCalls)
        client.disconnect()
    }

    @Test
    fun oldPlaylistRequestCannotOverwriteTheSelectedPlaylist() = runBlocking {
        val oldPlaylistBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            playlistBlockers = mapOf("old" to oldPlaylistBlocker),
            playlistTracks = mapOf(
                "old" to listOf(remoteTrack("old-track")),
                "new" to listOf(remoteTrack("new-track")),
            ),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)

        client.refreshPlaylistTracks(EchoRemotePlaylist("old", "Old", null, 1))
        delay(10)
        client.refreshPlaylistTracks(EchoRemotePlaylist("new", "New", null, 1))
        delay(20)
        oldPlaylistBlocker.complete(Unit)
        delay(20)

        assertNull(client.library.value.loadingPlaylistId)
        assertEquals(listOf("new-track"), client.library.value.playlistTracks["new"]?.map { it.id })
        assertTrue(client.library.value.playlistTracks["old"].isNullOrEmpty())
        assertNull(client.library.value.error)
        client.disconnect()
    }

    @Test
    fun disconnectedPhoneStreamFailureCannotRestoreAnOldError() = runBlocking {
        val streamBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            streamBlocker = streamBlocker,
            failStream = true,
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)

        client.playTrackOnPhone(
            track = remoteTrack("phone-track"),
            onTrackReady = { error("failed stream must not become playable") },
        )
        delay(10)
        client.disconnect()
        streamBlocker.complete(Unit)
        delay(20)

        assertNull(client.library.value.error)
        assertEquals(EchoRemoteConnectionState.Disconnected, client.status.value.connectionState)
    }

    @Test
    fun statusRetryDoesNotConsumePairingSecretTwice() = runBlocking {
        val pairingEndpoint = endpoint.copy(
            token = "one-time-secret",
            protocolVersion = app.echo.android.model.connect.EchoProtocolVersion(2, 0),
            pairingId = "pair-1",
            pairingSecret = "one-time-secret",
        )
        val transport = FakeEchoLinkTransport(failStatusTimes = 1)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(pairingEndpoint, refreshLibraryOnConnect = false)
        delay(50)
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        assertEquals("access-token", client.status.value.endpoint?.token)
        assertEquals(1, transport.pairingCalls)
        assertEquals(2, transport.statusCalls)
        client.disconnect()
    }

    @Test
    fun exhaustedPairingStopsInError() = runBlocking {
        val pairingEndpoint = endpoint.copy(
            token = "one-time-secret",
            protocolVersion = app.echo.android.model.connect.EchoProtocolVersion(2, 0),
            pairingId = "pair-1",
            pairingSecret = "one-time-secret",
        )
        val transport = FakeEchoLinkTransport(failPairing = true)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(pairingEndpoint, refreshLibraryOnConnect = false)
        delay(50)
        assertEquals(EchoRemoteConnectionState.Error, client.status.value.connectionState)
        assertEquals(2, transport.pairingCalls)
        client.disconnect()
    }

    @Test
    fun playTracksOnPhonePreservesTheQueueAndResolvesOnlyTheSelectedTrack() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)
        var received: List<String> = emptyList()
        var start = -1
        client.playTracksOnPhone(
            tracks = listOf(remoteTrack("a"), remoteTrack("b"), remoteTrack("c")),
            startIndex = 1,
            onQueueReady = { queue, index ->
                received = queue.map { it.id }
                start = index
            },
        )
        delay(50)
        assertEquals(1, transport.streamCalls)
        assertEquals(listOf("a", "b", "c"), received.map(EchoLinkPlaybackUri::trackIdFromMediaId))
        assertEquals(1, start)
        client.disconnect()
    }

    @Test
    fun phoneQueueStartsAtTheSelectedOccurrenceAfterFilteringUnavailableTracks() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, refreshLibraryOnConnect = false)
            val repeated = remoteTrack("a")
            val ready = CompletableDeferred<Pair<List<EchoTrack>, Int>>()
            client.playTracksOnPhone(
                tracks = listOf(repeated, remoteTrack("unavailable").copy(canPlayOnPhone = false), remoteTrack("b"), repeated),
                startIndex = 3,
                onQueueReady = { queue, index -> ready.complete(queue to index) },
            )

            val (queue, index) = withTimeout(2_000) { ready.await() }
            val source = EchoLinkRequestPolicy.playbackSourceKey(endpoint)
            assertEquals(listOf("a", "b", "a").map { EchoLinkPlaybackUri.mediaId(it, source) }, queue.map { it.id })
            assertEquals(2, index)
            assertEquals(EchoLinkPlaybackUri.persistUri("a", source), queue.first().uri)
            assertTrue(EchoLinkPlaybackUri.isOneShotStreamUri(queue[index].uri))
            assertEquals(1, transport.streamCalls)
        } finally { client.disconnect() }
    }

    @Test
    fun queuedAndRestoredTracksOnlyResolveAgainstTheirSourcePc() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, refreshLibraryOnConnect = false)
            val ready = CompletableDeferred<List<EchoTrack>>()
            client.playTracksOnPhone(listOf(remoteTrack("a"), remoteTrack("b")), 0,
                onQueueReady = { queue, _ -> ready.complete(queue) })
            val (selected, next) = withTimeout(2_000) { ready.await() }
            val restored = EchoLinkPlaybackUri.persistableUri(selected.id, selected.uri)
            val source = EchoLinkRequestPolicy.playbackSourceKey(endpoint)
            assertEquals(source, EchoLinkPlaybackUri.sourceKey("", restored))
            assertEquals("a", EchoLinkPlaybackUri.trackIdFromPersistUri(restored))
            assertEquals(source, EchoLinkPlaybackUri.sourceKey("", next.uri))
            assertFalse(restored.contains(endpoint.token) && endpoint.token.isNotBlank())

            client.connect(endpoint.copy(host = "192.168.1.21"), refreshLibraryOnConnect = false)
            assertNull(client.resolvePhoneStreamUrl("a", restored))
            assertNull(client.resolvePhoneStreamUrl("b", next.uri))
            assertNull(client.handoffPhoneQueueToPc(listOf(remoteTrack("a")), 0, 0L, sourceKey = source))
            assertEquals(1, transport.streamCalls)

            client.connect(endpoint, refreshLibraryOnConnect = false)
            assertNotNull(client.resolvePhoneStreamUrl("b", next.uri))
            assertEquals(2, transport.streamCalls)
        } finally { client.disconnect() }
    }

    @Test
    fun playlistTracks404DoesNotLoadTheGeneralLibrary() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(50)
        client.refreshPlaylistTracks(
            EchoRemotePlaylist(id = "missing", name = "Missing", artworkUrl = null, trackCount = 0),
        )
        delay(50)
        assertEquals(1, transport.playlistTrackCalls)
        assertEquals(0, transport.libraryTrackCalls)
        assertTrue(client.library.value.error?.contains("404") == true)
        assertTrue(client.library.value.playlistTracks["missing"].isNullOrEmpty())
        client.disconnect()
    }

    @Test
    fun smallLibraryPagesDoNotSkipTracksAndDuplicateRefreshesShareTheFirstPage() = runBlocking {
        val firstPageBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            libraryTotalCount = 205,
            trackPageBlockers = mapOf(1 to firstPageBlocker),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        try {
            withTimeout(2_000) {
                client.connect(endpoint)
                transport.firstLibraryTrackRequest.await()
                client.refreshLibrary()

                firstPageBlocker.complete(Unit)
                val first = client.library.first { !it.isLoading }
                assertEquals(100, first.tracks.size)
                assertEquals(205, first.totalCount)

                client.loadMoreTracks()
                client.library.first { it.tracks.size > first.tracks.size }
                client.loadMoreTracks()
                val last = client.library.first { it.tracks.size == it.totalCount }
                assertEquals((0 until 205).map { "track-$it" }, last.tracks.map { it.id })
                assertFalse(last.isLoadingMore)
                client.loadMoreTracks()
                yield()
                assertEquals(3, transport.libraryTrackCalls)
            }
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun playlistTracksLoadedDuringStreamingRefreshSurviveLaterPublishes() = runBlocking {
        val pageBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            libraryPageSize = 2,
            libraryTotalCount = 8,
            trackPageBlockers = mapOf(2 to pageBlocker),
            playlistTracks = mapOf("pl" to listOf(remoteTrack("pl-track"))),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)

        // 首页发布后第 2 页被卡住:模拟流式刷新进行中用户点开歌单
        client.refreshLibrary()
        delay(20)
        client.refreshPlaylistTracks(EchoRemotePlaylist("pl", "PL", null, 1))
        delay(20)
        assertEquals(listOf("pl-track"), client.library.value.playlistTracks["pl"]?.map { it.id })

        // 滚到末尾再取的下一页不得清掉已加载的歌单曲目
        client.loadMoreTracks()
        delay(10)
        pageBlocker.complete(Unit)
        delay(40)
        assertEquals(4, client.library.value.tracks.size)
        assertEquals(listOf("pl-track"), client.library.value.playlistTracks["pl"]?.map { it.id })
        client.loadMoreTracks()
        delay(20)
        client.loadMoreTracks()
        delay(20)
        assertFalse(client.library.value.isLoadingMore)
        assertEquals(8, client.library.value.tracks.size)
        assertEquals(listOf("pl-track"), client.library.value.playlistTracks["pl"]?.map { it.id })
        client.disconnect()
    }

    @Test
    fun streamingRefreshKeepsTheLoadingPlaylistIndicator() = runBlocking {
        val pageBlocker = CompletableDeferred<Unit>()
        val playlistBlocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(
            libraryPageSize = 2,
            libraryTotalCount = 4,
            trackPageBlockers = mapOf(2 to pageBlocker),
            playlistBlockers = mapOf("pl" to playlistBlocker),
            playlistTracks = mapOf("pl" to listOf(remoteTrack("pl-track"))),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)

        client.refreshLibrary()
        delay(20)
        client.refreshPlaylistTracks(EchoRemotePlaylist("pl", "PL", null, 1))
        delay(20)
        assertEquals("pl", client.library.value.loadingPlaylistId)

        // 歌单仍在加载时再取歌曲下一页:加载指示器不得凭空消失
        client.loadMoreTracks()
        delay(10)
        pageBlocker.complete(Unit)
        delay(40)
        assertFalse(client.library.value.isLoadingMore)
        assertEquals("pl", client.library.value.loadingPlaylistId)

        playlistBlocker.complete(Unit)
        delay(20)
        assertNull(client.library.value.loadingPlaylistId)
        assertEquals(listOf("pl-track"), client.library.value.playlistTracks["pl"]?.map { it.id })
        client.disconnect()
    }

    @Test
    fun handoffAcknowledgementSurvivesStatusPolling() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(commandBlocker = blocker)
        val client = EchoRemoteClient(this, transport, statusPollIntervalMs = 5)
        client.connect(endpoint, false)
        delay(20)
        var acknowledged = false
        client.handoffToPc(remoteTrack("song"), 1200) { acknowledged = true }
        delay(25)
        assertFalse(acknowledged)
        blocker.complete(Unit)
        delay(20)
        assertTrue(acknowledged)
        client.disconnect()
    }

    @Test
    fun failedHandoffDoesNotAcknowledgeOrPauseThePhone() = runBlocking {
        val client = EchoRemoteClient(this, FakeEchoLinkTransport(failCommand = true))
        client.connect(endpoint, false)
        delay(20)
        var acknowledged = false
        client.handoffToPc(remoteTrack("song"), 1200) { acknowledged = true }
        delay(20)
        assertFalse(acknowledged)
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        client.disconnect()
    }

    @Test
    fun commandFailuresStayVisibleEvenWhenRealtimeStatusArrives() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val client = EchoRemoteClient(this, FakeEchoLinkTransport(commandBlocker = blocker, failCommand = true))
        client.setForeground(false)
        try {
            client.connect(endpoint, false)
            delay(20)
            client.send(EchoRemoteCommand.Next)
            delay(10)
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(EchoRemotePlaybackSnapshot(positionMs = 42)))
            blocker.complete(Unit)
            delay(10)
            assertEquals("command failed", client.status.value.error)
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(EchoRemotePlaybackSnapshot(positionMs = 84)))
            assertEquals("command failed", client.status.value.error)
            assertEquals(84L, client.status.value.playback.positionMs)
        } finally {
            client.disconnect()
        }
        assertNull(client.status.value.error)
    }

    @Test
    fun atomicPhoneCastSendsTheSelectedOccurrenceAndPositionInOneCommand() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        client.setForeground(false)
        try {
            client.connect(endpoint, false)
            delay(20)
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(
                EchoRemotePlaybackSnapshot(supportsAtomicPhoneQueue = true)))
            val item = EchoRemoteStreamItem("same", "http://127.0.0.1/song.flac", "Song", "Artist")
            var acknowledged = false
            client.castRemoteQueueToPc(listOf(item, item), 1, 42000, onSuccess = { acknowledged = true })
            delay(20)
            assertTrue(acknowledged)
            assertEquals(1, transport.commands.size)
            val command = transport.commands.single() as EchoRemoteCommand.QueueReplaceRemote
            assertEquals(42000L, command.positionMs)
            assertEquals(1, command.startIndex)
        } finally { client.disconnect() }
    }

    @Test
    fun failedCommandKeepsTheSessionConnected() = runBlocking {
        val client = EchoRemoteClient(this, FakeEchoLinkTransport(failCommand = true))
        client.connect(endpoint, false)
        delay(20)
        client.send(EchoRemoteCommand.SeekTo(12_000))
        delay(20)
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        client.disconnect()
    }

    @Test
    fun commandAuthRejectionStopsRetries() = runBlocking {
        val transport = FakeEchoLinkTransport(
            failCommand = true,
            commandErrorCode = 401,
        )
        val client = EchoRemoteClient(this, transport, statusPollIntervalMs = 60_000)
        client.connect(endpoint, false)
        delay(20)
        assertEquals(1, transport.statusCalls)
        client.send(EchoRemoteCommand.PlayPause)
        delay(30)
        assertEquals(EchoRemoteConnectionState.Error, client.status.value.connectionState)
        client.setForeground(true)
        delay(15)
        assertEquals(1, transport.statusCalls)
        client.disconnect()
    }

    @Test
    fun disconnectedHandoffDoesNotAcknowledge() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val client = EchoRemoteClient(this, FakeEchoLinkTransport(commandBlocker = blocker))
        client.connect(endpoint, false)
        delay(20)
        var acknowledged = false
        client.handoffToPc(remoteTrack("song"), 1200) { acknowledged = true }
        delay(10)
        client.disconnect()
        blocker.complete(Unit)
        delay(20)
        assertFalse(acknowledged)
    }

    @Test
    fun canSendQueueReplaceForALinkedQueue() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(50)
        client.playQueueOnPc(listOf(remoteTrack("a"), remoteTrack("b"), remoteTrack("c")), startIndex = 1)
        delay(50)
        val replace = transport.commands.filterIsInstance<EchoRemoteCommand.QueueReplace>().single()
        assertEquals(listOf("a", "b", "c"), replace.trackIds)
        assertEquals("b", replace.startTrackId)
        assertEquals(1, replace.startIndex)
        transport.commands.clear()
        val noId = remoteTrack("missing").copy(id = null)
        client.playQueueOnPc(listOf(remoteTrack("a"), noId, remoteTrack("b"), remoteTrack("a")), startIndex = 3)
        delay(50)
        val repeated = transport.commands.filterIsInstance<EchoRemoteCommand.QueueReplace>().single()
        assertEquals(listOf("a", "b", "a"), repeated.trackIds)
        assertEquals("a", repeated.startTrackId)
        assertEquals(2, repeated.startIndex)
        transport.commands.clear()
        client.playQueueOnPc(listOf(remoteTrack("a"), noId, remoteTrack("b")), startIndex = 1)
        delay(50)
        val fallback = transport.commands.filterIsInstance<EchoRemoteCommand.QueueReplace>().single()
        assertEquals("a", fallback.startTrackId)
        assertEquals(0, fallback.startIndex)
        client.disconnect()
    }

    @Test
    fun multiTrackPcLibraryHandoffIsRejectedBeforeChangingThePcQueue() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            delay(20)
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(
                EchoRemotePlaybackSnapshot(supportsAtomicPhoneQueue = true)))
            var failure: Throwable? = null
            client.handoffPhoneQueueToPc(listOf(remoteTrack("a"), remoteTrack("b")), 1, 4200,
                onFailure = { failure = it })
            assertTrue(failure is EchoLinkAtomicQueueRequiredException)
            assertTrue((failure as EchoLinkAtomicQueueRequiredException).pcLibrary)
            assertTrue(transport.commands.isEmpty())
        } finally { client.disconnect() }
    }

    @Test
    fun singleTrackPcLibraryHandoffRemainsOneCommand() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            delay(20)
            var acknowledged = false
            client.handoffPhoneQueueToPc(listOf(remoteTrack("a")), 0, 4200,
                onSuccess = { acknowledged = true })?.join()
            assertEquals(EchoRemoteCommand.HandoffToPc("a", 4200), transport.commands.single())
            assertTrue(acknowledged)
        } finally { client.disconnect() }
    }

    @Test
    fun missingAlbumEndpointDoesNotFailTheTrackLibrary() = runBlocking {
        val transport = FakeEchoLinkTransport(failAlbums = true, libraryTotalCount = 2)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = true)
        delay(80)
        assertEquals(2, client.library.value.tracks.size)
        assertTrue(client.library.value.albumsUnavailable)
        assertNull(client.library.value.error)
        client.disconnect()
    }

    @Test
    fun albumTrack404DoesNotDisableAlbumBrowsing() = runBlocking {
        val album = EchoRemoteAlbum(id = "album-1", title = "Album", artist = "Artist", trackCount = 4)
        val transport = FakeEchoLinkTransport(
            libraryTotalCount = 3,
            albums = listOf(album),
            failAlbumTrackIds = setOf("album-1"),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = true)
        delay(80)
        client.refreshAlbumTracks(album)
        delay(40)
        assertFalse(client.library.value.albumsUnavailable)
        assertEquals(3, client.library.value.tracks.size)
        assertTrue(client.library.value.error?.contains("404") == true)
        client.disconnect()
    }

    @Test
    fun nestedFolder404DoesNotDisableFolderBrowsing() = runBlocking {
        val transport = FakeEchoLinkTransport(
            libraryTotalCount = 2,
            folderPages = mapOf(
                "" to EchoLinkFolderPage(
                    path = "",
                    folders = listOf(EchoRemoteFolder(path = "Music", name = "Music")),
                    tracks = emptyList(),
                ),
            ),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)
        client.refreshFolders("")
        delay(20)
        assertFalse(client.library.value.foldersUnavailable)
        client.refreshFolders("Music/Missing")
        delay(20)
        assertFalse(client.library.value.foldersUnavailable)
        assertEquals("Music", client.library.value.folders.single().name)
        client.disconnect()
    }

    @Test
    fun playOnPcFailureKeepsLoadedTracks() = runBlocking {
        val transport = FakeEchoLinkTransport(failCommand = true, libraryTotalCount = 4)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = true)
        delay(80)
        assertEquals(4, client.library.value.tracks.size)
        client.playQueueOnPc(listOf(remoteTrack("a"), remoteTrack("b")), startIndex = 0)
        delay(30)
        assertEquals(4, client.library.value.tracks.size)
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        client.disconnect()
    }

    @Test
    fun unstreamablePhonePlayKeepsLoadedTracks() = runBlocking {
        val transport = FakeEchoLinkTransport(libraryTotalCount = 5)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = true)
        delay(80)
        client.playTrackOnPhone(
            track = EchoRemoteTrack(
                id = "dsd",
                title = "DSD",
                artist = "Artist",
                album = null,
                artworkUrl = null,
                durationMs = 1_000,
                canPlayOnPhone = false,
            ),
            onTrackReady = { error("should not play") },
        )
        delay(20)
        assertEquals(5, client.library.value.tracks.size)
        client.disconnect()
    }

    @Test
    fun emptyLatinSearchKeepsPreviouslyLoadedTracks() = runBlocking {
        val transport = FakeEchoLinkTransport(
            libraryTotalCount = 6,
            emptyRemoteQueries = setOf("radiohead"),
        )
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = true)
        delay(80)
        assertEquals(6, client.library.value.tracks.size)
        client.refreshLibrary("radiohead")
        delay(50)
        assertEquals(6, client.library.value.tracks.size)
        assertEquals("radiohead", client.library.value.query)
        assertNull(client.library.value.trackResultQuery)
        client.disconnect()
    }

    @Test
    fun canSendPlayOnPcAndHandoffCommands() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(50)
        val track = EchoRemoteTrack(
            id = "track-1",
            title = "Song",
            artist = "Artist",
            album = "Album",
            artworkUrl = null,
            durationMs = 240_000,
            canPlayOnPhone = true,
        )
        client.playTrackOnPc(track)
        client.handoffToPc(track, 12_000)
        delay(50)
        assertTrue(transport.commands.any { it is EchoRemoteCommand.PlayTrackOnPc && it.trackId == "track-1" })
        assertTrue(transport.commands.any { it is EchoRemoteCommand.HandoffToPc && it.positionMs == 12_000L })
        client.disconnect()
    }

    @Test
    fun legacyPcMultiTrackCastIsRejectedWithoutSendingEitherCommand() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            client.connect(endpoint, false)
            delay(20)
            var failure: Throwable? = null
            client.castRemoteQueueToPc(listOf(
                EchoRemoteStreamItem("a", "http://phone/a", "A", "Artist"),
                EchoRemoteStreamItem("b", "http://phone/b", "B", "Artist")), 1, 3000,
                onFailure = { failure = it })
            assertTrue(failure is EchoLinkAtomicQueueRequiredException)
            assertFalse((failure as EchoLinkAtomicQueueRequiredException).pcLibrary)
            assertTrue(transport.commands.isEmpty())
        } finally { client.disconnect() }
    }

    @Test
    fun unsupportedCastCommandSurfacesUpgradeError() = runBlocking {
        val transport = FakeEchoLinkTransport(failCommand = true, commandErrorCode = 400)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)
        var failed = false
        client.castRemoteQueueToPc(
            items = listOf(EchoRemoteStreamItem("a", "http://phone/echo-link/cast/a", "A", "Artist")),
            startIndex = 0,
            positionMs = 0,
            onFailure = { failed = true },
            onSuccess = {},
        )
        delay(40)
        assertTrue(failed)
        assertTrue(!client.status.value.error.isNullOrBlank())
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        client.disconnect()
    }

    @Test
    fun refusesUnstreamablePhonePlayback() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(50)
        client.playTrackOnPhone(
            track = EchoRemoteTrack(
                id = "track-dsd",
                title = "DSD",
                artist = "Artist",
                album = null,
                artworkUrl = null,
                durationMs = 240_000,
                canPlayOnPhone = false,
            ),
            onTrackReady = { error("should not start phone playback") },
        )
        delay(20)
        assertEquals(0, transport.streamCalls)
        assertTrue(!client.library.value.error.isNullOrBlank())
        client.disconnect()
    }

    @Test
    fun destinationSwitchCancelsPhoneResolveAndKeepsPcConnection() = runBlocking {
        val blocker = CompletableDeferred<Unit>()
        val transport = FakeEchoLinkTransport(streamBlocker = blocker)
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0)
        client.connect(endpoint, refreshLibraryOnConnect = false)
        delay(20)
        val library = client.library.value
        var phoneStarted = false
        client.playTrackOnPhone(remoteTrack("song"), onTrackReady = { phoneStarted = true })
        delay(20)
        assertEquals(1, transport.streamCalls)

        client.cancelPhonePlaybackRequest()
        blocker.complete(Unit)
        delay(20)
        assertFalse(phoneStarted)
        assertEquals(1, transport.cancelledStreams)
        assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        assertEquals(library, client.library.value)

        // Returning to normal mode can start a new resolve with the same PC session.
        client.playTrackOnPhone(remoteTrack("song"), onTrackReady = { phoneStarted = true })
        delay(20)
        assertTrue(phoneStarted)
        assertEquals(2, transport.streamCalls)
        client.disconnect()
    }

    @Test
    fun partialEventsKeepQueueAndFullSnapshotsCanClearIt() = runBlocking {
        val client = EchoRemoteClient(this, FakeEchoLinkTransport())
        client.setForeground(false)
        try {
            client.connect(endpoint, refreshLibraryOnConnect = false)
            delay(20)
            val queue = app.echo.android.model.connect.EchoRemotePlaybackQueue(
                currentTrackId = "a", items = listOf(remoteTrack("a"), remoteTrack("b")),
            )
            client.ingest(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(
                EchoRemotePlaybackSnapshot(queue = queue)))
            val event = parseEchoLinkEventData(
                """{"snapshot":{"state":"playing","track":{"id":"b","title":"B","artist":"Artist"},"playbackOrder":"shuffle"}}""",
                endpoint,
            )!!
            client.ingest(event)
            assertEquals(queue.items, client.status.value.playback.queue.items)
            assertEquals("b", client.status.value.playback.queue.currentTrackId)
            assertEquals(app.echo.android.model.connect.EchoRemotePlaybackOrder.Shuffle, client.status.value.playback.playbackOrder)
            client.ingest(parseEchoLinkEventData("""{"snapshot":{"queue":{"items":[]}}}""", endpoint)!!)
            assertTrue(client.status.value.playback.queue.items.isEmpty())
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun v2EventsUpdatePlaybackWithoutWaitingForPoll() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport, connectRetryDelayMs = 0, statusPollIntervalMs = 5_000)
        client.connect(endpoint.copy(supportsV2Events = true), refreshLibraryOnConnect = false)
        delay(40)
        assertEquals(1, transport.eventTicketCalls)
        assertEquals(1, transport.eventSubscriptions)
        transport.emitSnapshot(
            EchoRemotePlaybackSnapshot(
                state = app.echo.android.model.connect.EchoRemotePlaybackState.Playing,
                positionMs = 42L,
                queue = app.echo.android.model.connect.EchoRemotePlaybackQueue(
                    currentTrackId = "a",
                    items = listOf(remoteTrack("a"), remoteTrack("b")),
                ),
            ),
        )
        delay(10)
        assertEquals(42L, client.status.value.playback.positionMs)
        assertEquals(2, client.status.value.playback.queue.items.size)
        val latest = client.status.value.playback
        repeat(100) { transport.emitSnapshot(latest.copy(positionMs = it.toLong())) }
        // Transport callbacks enqueue snapshots; owner state changes only when its scope runs.
        assertEquals(42L, client.status.value.playback.positionMs)
        delay(10)
        assertEquals(99L, client.status.value.playback.positionMs)
        client.disconnect()
    }

    @Test
    fun eventStreamRecoversFromTransientFailuresAndStopsInBackground() = runBlocking {
        val transport = FakeEchoLinkTransport().apply { eventTicketFailuresRemaining = 1 }
        val client = EchoRemoteClient(this, transport, eventRetryDelayMs = 5)
        try {
            client.connect(endpoint.copy(supportsV2Events = true), false)
            delay(50)
            assertEquals(2, transport.eventTicketCalls)
            assertEquals(1, transport.eventSubscriptions)
            transport.closeEvents(java.io.IOException("lost connection"))
            delay(30)
            assertEquals(2, transport.eventSubscriptions)
            val calls = transport.eventTicketCalls
            transport.closeEvents(java.io.IOException("background disconnect"))
            client.setForeground(false)
            delay(30)
            assertEquals(calls, transport.eventTicketCalls)
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun repeatedEventFailureHasABoundedRetryBudget() = runBlocking {
        val transport = FakeEchoLinkTransport().apply { eventTicketFailuresRemaining = 100 }
        val client = EchoRemoteClient(this, transport, eventRetryDelayMs = 5)
        try {
            client.connect(endpoint.copy(supportsV2Events = true), false)
            delay(80)
            assertEquals(4, transport.eventTicketCalls)
            delay(30)
            assertEquals(4, transport.eventTicketCalls)
            assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun oldEventCallbacksCannotOverwriteAReconnectedPcWithTheSameId() = runBlocking {
        val transport = FakeEchoLinkTransport()
        val client = EchoRemoteClient(this, transport)
        try {
            val first = endpoint.copy(supportsV2Events = true)
            client.connect(first, false)
            delay(20)
            val oldEvent = transport.eventListeners.single()
            val oldClose = transport.closeListeners.single()
            val second = first.copy(token = "new-access-token")
            client.connect(second, false)
            delay(20)
            oldEvent(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(
                EchoRemotePlaybackSnapshot(positionMs = 999L),
            ))
            oldClose(EchoLinkHttpException("old credential revoked", 401))
            transport.emitSnapshot(EchoRemotePlaybackSnapshot(positionMs = 42L))
            delay(20)
            assertEquals("new-access-token", client.status.value.endpoint?.token)
            assertEquals(42L, client.status.value.playback.positionMs)
            assertEquals(EchoRemoteConnectionState.Connected, client.status.value.connectionState)
        } finally {
            client.disconnect()
        }
    }

    @Test
    fun phonePlaybackTrackPersistsStableIdNotOneShotStream() {
        val phoneTrack = remoteTrack("pc-42").toPhonePlaybackTrack(
            "http://192.168.1.20:26789/echo-link/media/token",
        )
        val persistUri = app.echo.android.model.playback.EchoLinkPlaybackUri.persistableUri(
            phoneTrack.id,
            phoneTrack.uri,
        )
        assertEquals("echo-link:pc-42", phoneTrack.id)
        assertTrue(app.echo.android.model.playback.EchoLinkPlaybackUri.isOneShotStreamUri(phoneTrack.uri))
        assertEquals("echo-link://track/pc-42", persistUri)
        assertTrue(
            app.echo.android.model.playback.EchoLinkPlaybackUri.requiresStreamResolve(
                phoneTrack.id,
                persistUri,
            ),
        )
        assertFalse(app.echo.android.model.playback.EchoLinkPlaybackUri.isOneShotStreamUri(persistUri))
    }
}

private fun remoteTrack(id: String): EchoRemoteTrack =
    EchoRemoteTrack(
        id = id,
        title = "Song $id",
        artist = "Artist",
        album = "Album",
        artworkUrl = null,
        durationMs = 1_000,
        canPlayOnPhone = true,
    )

internal class FakeEchoLinkTransport(
    private val failPairing: Boolean = false,
    var statusError: Throwable? = null,
    private val playlistListBlocker: CompletableDeferred<Unit>? = null,
    private val commandBlocker: CompletableDeferred<Unit>? = null,
    private val failCommand: Boolean = false,
    private val commandErrorCode: Int? = null,
    private val failStatusTimes: Int = 0,
    private val libraryPageSize: Int = 500,
    private val libraryTotalCount: Int = 0,
    private val pairingBlocker: CompletableDeferred<Unit>? = null,
    private val trackBlockers: Map<String, CompletableDeferred<Unit>> = emptyMap(),
    private val trackPageBlockers: Map<Int, CompletableDeferred<Unit>> = emptyMap(),
    private val statusDelayAfterFirstMs: Long = 0L,
    private val playlistBlockers: Map<String, CompletableDeferred<Unit>> = emptyMap(),
    private val playlistTracks: Map<String, List<EchoRemoteTrack>> = emptyMap(),
    private val streamBlocker: CompletableDeferred<Unit>? = null,
    private val failStream: Boolean = false,
    private val failedStreamIds: Set<String> = emptySet(),
    private val streamExpiresAtEpochMs: Long? = null,
    private val failAlbums: Boolean = false,
    private val albums: List<EchoRemoteAlbum> = emptyList(),
    private val failAlbumTrackIds: Set<String> = emptySet(),
    private val folderPages: Map<String, EchoLinkFolderPage> = emptyMap(),
    private val emptyRemoteQueries: Set<String> = emptySet(),
) : EchoLinkTransport {
    var statusCalls = 0
    var maxConcurrentStatusCalls = 0
    private var activeStatusCalls = 0
    var pairingCalls = 0
    var libraryTrackCalls = 0
    var libraryAlbumCalls = 0
    var libraryPlaylistCalls = 0
    val firstLibraryTrackRequest = CompletableDeferred<Unit>()
    val firstLibraryPlaylistRequest = CompletableDeferred<Unit>()
    var playlistTrackCalls = 0
    var streamCalls = 0
    var cancelledStreams = 0
    val commands = mutableListOf<EchoRemoteCommand>()

    override suspend fun completePairing(endpoint: EchoRemoteEndpoint): EchoRemoteEndpoint {
        pairingBlocker?.await()
        if (!endpoint.needsV2PairExchange) return endpoint
        pairingCalls += 1
        if (failPairing || pairingCalls > 1) {
            throw EchoLinkHttpException("PC ECHO request failed (401): invalid_or_expired_pairing")
        }
        return endpoint.copy(
            token = "access-token",
            pairingId = null,
            pairingSecret = null,
            protocolVersion = app.echo.android.model.connect.EchoProtocolVersion.Current,
            supportsV2Events = true,
        )
    }

    var eventTicketCalls = 0
    var eventSubscriptions = 0
    var failEventTicket = false
    var eventTicketFailuresRemaining = 0
    val eventListeners = mutableListOf<(app.echo.android.model.connect.EchoRemoteMessage) -> Unit>()
    val closeListeners = mutableListOf<(Throwable?) -> Unit>()
    private var eventListener: ((app.echo.android.model.connect.EchoRemoteMessage) -> Unit)? = null
    private var closeListener: ((Throwable?) -> Unit)? = null

    override suspend fun createEventTicket(endpoint: EchoRemoteEndpoint): EchoLinkEventTicket {
        eventTicketCalls += 1
        if (eventTicketFailuresRemaining > 0) {
            eventTicketFailuresRemaining -= 1
            throw EchoLinkHttpException("temporary event failure", 503)
        }
        if (failEventTicket) throw EchoLinkHttpException("events unavailable", 404)
        return EchoLinkEventTicket(
            ticket = "ticket-1",
            eventsUrl = okhttp3.HttpUrl.Builder()
                .scheme(endpoint.scheme)
                .host(endpoint.host)
                .port(endpoint.port)
                .addPathSegment("echo-link")
                .addPathSegment("v2")
                .addPathSegment("events")
                .addQueryParameter("ticket", "ticket-1")
                .build(),
        )
    }

    override fun subscribeEvents(
        endpoint: EchoRemoteEndpoint,
        ticket: EchoLinkEventTicket,
        onEvent: (app.echo.android.model.connect.EchoRemoteMessage) -> Unit,
        onClosed: (Throwable?) -> Unit,
    ): EchoLinkEventSubscription {
        eventSubscriptions += 1
        eventListener = onEvent
        closeListener = onClosed
        eventListeners += onEvent
        closeListeners += onClosed
        return EchoLinkEventSubscription {
            if (eventListener === onEvent) eventListener = null
            if (closeListener === onClosed) closeListener = null
        }
    }

    fun closeEvents(error: Throwable?) { closeListener?.invoke(error) }

    fun emitSnapshot(snapshot: EchoRemotePlaybackSnapshot) {
        eventListener?.invoke(app.echo.android.model.connect.EchoRemoteMessage.StatusSnapshot(snapshot))
    }

    override suspend fun fetchStatus(endpoint: EchoRemoteEndpoint): EchoLinkStatusResponse {
        statusCalls += 1
        statusError?.let { throw it }
        activeStatusCalls += 1
        maxConcurrentStatusCalls = maxOf(maxConcurrentStatusCalls, activeStatusCalls)
        try {
            if (statusCalls > 1 && statusDelayAfterFirstMs > 0L) {
                delay(statusDelayAfterFirstMs)
            }
            if (statusCalls <= failStatusTimes) {
                throw EchoLinkHttpException("PC ECHO request failed (503): starting")
            }
            return EchoLinkStatusResponse(
                deviceName = endpoint.name,
                playback = EchoRemotePlaybackSnapshot(),
            )
        } finally {
            activeStatusCalls -= 1
        }
    }

    override suspend fun sendCommand(
        endpoint: EchoRemoteEndpoint,
        command: EchoRemoteCommand,
    ): EchoLinkStatusResponse {
        commands += command
        commandBlocker?.await()
        if (failCommand) throw EchoLinkHttpException("command failed", commandErrorCode)
        return EchoLinkStatusResponse(deviceName = endpoint.name, playback = EchoRemotePlaybackSnapshot())
    }

    override suspend fun fetchTracks(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkTrackPage {
        libraryTrackCalls += 1
        firstLibraryTrackRequest.complete(Unit)
        trackBlockers[query]?.await()
        trackPageBlockers[page]?.await()
        if (query in emptyRemoteQueries) {
            return EchoLinkTrackPage(tracks = emptyList(), totalCount = 0)
        }
        val effectivePageSize = pageSize.coerceAtMost(libraryPageSize)
        val start = (page - 1) * effectivePageSize
        if (start >= libraryTotalCount) {
            return EchoLinkTrackPage(tracks = emptyList(), totalCount = libraryTotalCount)
        }
        val end = minOf(libraryTotalCount, start + effectivePageSize)
        val tracks = (start until end).map { index ->
            EchoRemoteTrack(
                id = "track-$index",
                title = "Song $index",
                artist = "Artist",
                album = "Album",
                artworkUrl = null,
                durationMs = 1_000,
            )
        }
        return EchoLinkTrackPage(tracks = tracks, totalCount = libraryTotalCount)
    }

    override suspend fun fetchPlaylists(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkPlaylistPage {
        libraryPlaylistCalls += 1
        firstLibraryPlaylistRequest.complete(Unit)
        playlistListBlocker?.await()
        return EchoLinkPlaylistPage(playlists = emptyList())
    }

    override suspend fun fetchAlbums(
        endpoint: EchoRemoteEndpoint,
        query: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkAlbumPage {
        libraryAlbumCalls += 1
        if (failAlbums) throw EchoLinkHttpException("PC ECHO request failed (404): albums_not_found", 404)
        return EchoLinkAlbumPage(albums = albums, totalCount = albums.size)
    }

    override suspend fun fetchAlbumTracks(
        endpoint: EchoRemoteEndpoint,
        albumId: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkTrackPage {
        if (albumId in failAlbumTrackIds || albums.none { it.id == albumId }) {
            throw EchoLinkHttpException("PC ECHO request failed (404): album_not_found", 404)
        }
        return EchoLinkTrackPage(tracks = emptyList(), totalCount = 0)
    }

    override suspend fun fetchFolders(
        endpoint: EchoRemoteEndpoint,
        path: String,
    ): EchoLinkFolderPage {
        folderPages[path]?.let { return it }
        throw EchoLinkHttpException("PC ECHO request failed (404): folders_not_found", 404)
    }

    override suspend fun fetchPlaylistTracks(
        endpoint: EchoRemoteEndpoint,
        playlistId: String,
        page: Int,
        pageSize: Int,
    ): EchoLinkTrackPage {
        playlistTrackCalls += 1
        playlistBlockers[playlistId]?.await()
        playlistTracks[playlistId]?.let { tracks ->
            return EchoLinkTrackPage(tracks = tracks.drop((page - 1) * pageSize).take(pageSize), totalCount = tracks.size)
        }
        throw EchoLinkHttpException("PC ECHO request failed (404): playlist_not_found")
    }

    override suspend fun resolveStream(endpoint: EchoRemoteEndpoint, trackId: String): EchoLinkStreamResponse {
        streamCalls += 1
        try { streamBlocker?.await() } catch (cancelled: kotlinx.coroutines.CancellationException) {
            cancelledStreams += 1
            throw cancelled
        }
        if (failStream || trackId in failedStreamIds) {
            throw EchoLinkHttpException("PC ECHO request failed (503): stream_unavailable")
        }
        return EchoLinkStreamResponse(
            streamUrl = "http://192.168.1.20:26789/echo-link/media/token-$streamCalls",
            track = null,
            expiresAtEpochMs = streamExpiresAtEpochMs,
        )
    }

    override suspend fun fetchLyrics(endpoint: EchoRemoteEndpoint, trackId: String): EchoRemoteLyrics? = null
}
