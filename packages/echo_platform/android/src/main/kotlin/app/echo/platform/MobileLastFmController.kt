package app.echo.platform

import android.os.SystemClock
import app.echo.android.EchoScrobbleOutbox
import app.echo.android.ScrobbleAccount
import app.echo.android.scrobbleFingerprint
import app.echo.android.data.EchoAppSettings
import app.echo.android.data.LastFmApiException
import app.echo.android.data.LastFmClient
import app.echo.android.data.LastFmCredentials
import app.echo.android.data.LastFmTrack
import app.echo.android.data.PendingScrobble
import app.echo.android.data.ScrobbleOutboxStore
import app.echo.android.data.lastFmCredentialsOrNull
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.model.settings.LastFmActivity
import app.echo.android.playback.EchoPlaybackListen
import app.echo.android.playback.EchoPlaybackSurfaceSnapshot
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Tracks Media3 playback occurrences for Last.fm. ListenBrainz keeps its existing policy. */
internal class MobileLastFmController(
    private val scope: CoroutineScope,
    store: ScrobbleOutboxStore,
    canSend: () -> Boolean,
    private val invalidSession: suspend (LastFmCredentials) -> Unit,
    private val client: LastFmClient = LastFmClient(),
) {
    data class Status(val pendingCount: Int = 0, val lastError: Boolean? = null)

    private data class Active(
        val occurrence: Long,
        val baselineMs: Long,
        val startedAt: Long,
        var track: LastFmTrack,
        var queued: Boolean = false,
        var nowPlayingSent: Boolean = false,
        var nextNowPlayingAt: Long = 0,
    )

    private var account: LastFmCredentials? = null
    private var fingerprint: String? = null
    private var enabled = false
    private var active: Active? = null
    private var nowPlayingJob: Job? = null
    private var nowPlayingOptions = true
    private var lastNowPlaying: Pair<LastFmTrack, Long>? = null

    private val _activity = MutableStateFlow(LastFmActivity())
    val activity: StateFlow<LastFmActivity> = _activity
    private val _uiState = MutableStateFlow(Status())
    val uiState: StateFlow<Status> = _uiState

    private val outbox = EchoScrobbleOutbox(
        scope = scope,
        store = store,
        claimBeforeSend = true,
        canSend = canSend,
        submit = { credentials: LastFmCredentials, listen ->
            client.scrobble(credentials, LastFmTrack(
                listen.trackId, listen.title, listen.artist, listen.album, listen.durationMs,
            ), listen.startedAtEpochSeconds).also {
                if ((it.exceptionOrNull() as? LastFmApiException)?.requiresAuthorization == true) {
                    invalidSession(credentials)
                }
            }
        },
        status = { listen, pending, error ->
            _uiState.value = Status(pending.coerceAtLeast(0), true.takeIf { error != null })
            if (listen != null && error == null) {
                _activity.update { it.copy(lastScrobbleAt = System.currentTimeMillis()) }
            }
        },
    )

    fun retryPendingWhenConnected() = outbox.retryWhenConnected()

    fun start(settings: Flow<EchoAppSettings>, playback: Flow<EchoPlaybackSurfaceSnapshot>) {
        scope.launch {
            combine(settings, playback) { prefs, surface -> prefs to surface }
                .collect { (prefs, surface) -> observe(prefs, surface) }
        }
    }

    private suspend fun observe(prefs: EchoAppSettings, surface: EchoPlaybackSurfaceSnapshot) {
        val credentials = prefs.lastFmCredentialsOrNull()
        val accountChanged = credentials != account
        val wasEnabled = enabled
        enabled = prefs.lastFmEnabled && credentials != null
        val newSession = accountChanged || !wasEnabled
        if (accountChanged) {
            account = credentials
            fingerprint = credentials?.let { scrobbleFingerprint(it.apiKey, it.sessionKey) }
            _activity.value = LastFmActivity()
            _uiState.value = Status()
        }
        if (accountChanged || !enabled) {
            active = null
            nowPlayingJob?.cancel()
            lastNowPlaying = null
            clearTrack()
        }
        val options = prefs.lastFmOptions
        outbox.configure(credentials?.let {
            ScrobbleAccount(checkNotNull(fingerprint), it, enabled && options.scrobbleEnabled)
        })
        if (!enabled || credentials == null) return
        if (nowPlayingOptions && !options.nowPlayingEnabled) nowPlayingJob?.cancel()
        nowPlayingOptions = options.nowPlayingEnabled

        val sample = surface.listen
        val previous = active
        if (previous != null && previous.occurrence != sample?.occurrence) {
            nowPlayingJob?.cancel()
            surface.finishedListen?.takeIf { it.occurrence == previous.occurrence }?.let {
                if (options.scrobbleEnabled) queue(previous, it)
            }
            active = null
        }
        val track = surface.mediaId?.let { id ->
            MobileLastFmRules.track(EchoTrackRef(id = id, uri = surface.playUri.orEmpty(),
                title = surface.title, artist = surface.artist, album = surface.album,
                albumArtist = surface.albumArtist, durationMs = surface.durationMs), surface.durationMs)
        }
        if (sample == null || sample.startedAtEpochSeconds <= 0 || track == null) {
            clearTrack()
            return
        }
        val session = active ?: Active(
            sample.occurrence,
            if (newSession) sample.playedMs else 0,
            if (newSession && sample.playedMs > 0) System.currentTimeMillis() / 1_000 else sample.startedAtEpochSeconds,
            track,
        ).also { active = it }
        session.track = track
        if (options.scrobbleEnabled) queue(session, sample)
        _activity.update { it.copy(
            artist = track.artist, title = track.title,
            playedSeconds = ((sample.playedMs - session.baselineMs).coerceAtLeast(0) + 500) / 1_000,
            thresholdSeconds = (MobileLastFmRules.thresholdMs(track.durationMs) + 500) / 1_000,
            scrobbled = session.queued,
        ) }
        if (surface.isPlaying && nowPlayingOptions) nowPlaying(credentials, session)
    }

    private suspend fun queue(session: Active, sample: EchoPlaybackListen) {
        if (session.queued || !MobileLastFmRules.shouldScrobble(session.track.durationMs, sample.playedMs - session.baselineMs)) return
        val owner = fingerprint ?: return
        val track = session.track
        try {
            session.queued = outbox.enqueue(PendingScrobble(owner, track.id, track.title, track.artist,
                track.album, track.durationMs, session.startedAt))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            _uiState.update { it.copy(lastError = true) }
        }
    }

    private fun nowPlaying(credentials: LastFmCredentials, session: Active) {
        val now = SystemClock.elapsedRealtime()
        if (session.nowPlayingSent || nowPlayingJob?.isActive == true || now < session.nextNowPlayingAt) return
        val track = session.track
        val last = lastNowPlaying
        if (last != null && last.first == track && now - last.second < 30_000) {
            session.nowPlayingSent = true
            return
        }
        session.nextNowPlayingAt = now + 30_000
        nowPlayingJob = scope.launch {
            val result = client.updateNowPlaying(credentials, track)
            if (account != credentials || active !== session || !enabled || !nowPlayingOptions) return@launch
            if (result.isSuccess) {
                session.nowPlayingSent = true
                lastNowPlaying = track to SystemClock.elapsedRealtime()
                _activity.update { it.copy(lastNowPlayingAt = System.currentTimeMillis()) }
                _uiState.update { it.copy(lastError = null) }
            } else {
                _uiState.update { it.copy(lastError = true) }
                if ((result.exceptionOrNull() as? LastFmApiException)?.requiresAuthorization == true) invalidSession(credentials)
            }
        }
    }

    private fun clearTrack() {
        _activity.update { it.copy(artist = "", title = "", playedSeconds = 0, thresholdSeconds = 0, scrobbled = false) }
    }
}
