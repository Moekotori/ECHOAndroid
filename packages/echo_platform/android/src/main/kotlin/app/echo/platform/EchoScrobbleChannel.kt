package app.echo.platform

import android.content.Context
import androidx.media3.common.util.UnstableApi
import app.echo.android.EchoScrobbleSession
import app.echo.android.ListenBrainzClient
import app.echo.android.data.EchoAppSettings
import app.echo.android.data.EchoSecretStore
import app.echo.android.data.EchoSettingsStore
import app.echo.android.data.LastFmApiException
import app.echo.android.data.LastFmClient
import app.echo.android.data.LastFmPendingAuth
import app.echo.android.data.LastFmPendingAuthStore
import app.echo.android.data.lastFmCredentialsOrNull
import app.echo.android.playback.EchoPlaybackProcessRuntime
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

@UnstableApi
internal class EchoScrobbleChannel(
    context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
) : EventChannel.StreamHandler, AutoCloseable {
    private val methods = MethodChannel(messenger, "app.echo.platform/scrobble")
    private val events = EventChannel(messenger, "app.echo.platform/scrobble/status")
    private val settings = EchoSettingsStore(context)
    private val pending = LastFmPendingAuthStore(EchoSecretStore(context))
    private val authChanged = MutableStateFlow(0)
    private val commands = Mutex()
    private var subscription: Job? = null
    private val session = sharedSession(context, settings)

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            if (call.method !in setOf("connectListenBrainz", "beginLastFm", "finishLastFm", "disconnect",
                    "setLastFmOption", "refreshLastFm", "importLastFm", "cancelLastFmImport")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            scope.launch {
                try {
                    val value = commands.withLock {
                        when (call.method) {
                            "connectListenBrainz" -> {
                                val token = requireNotNull(call.argument<String>("token")).trim()
                                require(token.length in 1..256)
                                val user = ListenBrainzClient().validateToken(token).getOrThrow()
                                settings.setListenBrainzToken(token)
                                session.listenBrainz.setConnected(user)
                                null
                            }
                            "beginLastFm" -> {
                                val key = MobileLastFmApplication.apiKey
                                val secret = MobileLastFmApplication.sharedSecret
                                val request = LastFmClient().createWebAuthToken(key, secret).getOrThrow()
                                withContext(Dispatchers.IO) {
                                    pending.write(LastFmPendingAuth(key, secret, request.token, System.currentTimeMillis()))
                                }
                                request.url
                            }
                            "finishLastFm" -> {
                                completeLastFm(automatic = call.argument<Boolean>("automatic") == true)
                                null
                            }
                            "setLastFmOption" -> {
                                setLastFmOption(requireNotNull(call.argument<String>("option")),
                                    requireNotNull(call.argument<Boolean>("enabled")))
                                null
                            }
                            "refreshLastFm" -> {
                                session.lastFm.retryPendingWhenConnected()
                                session.library.retry()
                                completeLastFm(automatic = true)
                                null
                            }
                            "importLastFm" -> {
                                val prefs = settings.appSettings.first()
                                check(prefs.lastFmEnabled && prefs.lastFmCredentialsOrNull() != null)
                                session.library.startImport()
                                null
                            }
                            "cancelLastFmImport" -> {
                                session.library.cancelImport()
                                null
                            }
                            else -> {
                                when (call.argument<String>("provider")) {
                                    "lastfm" -> {
                                        withContext(Dispatchers.IO) { pending.clear() }
                                        session.library.cancelImport()
                                        settings.clearLastFmCredentials(disable = false)
                                    }
                                    "listenbrainz" -> settings.clearListenBrainzToken()
                                    else -> error("Unknown listening service")
                                }
                                null
                            }
                        }
                    }
                    result.success(value)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: LastFmApiException) {
                    val code = when (error.code) {
                        14 -> "lastFmApprovalPending"
                        4, 15 -> "lastFmAuthorizationExpired"
                        9 -> "lastFmSessionExpired"
                        10, 26 -> "lastFmApplicationUnavailable"
                        else -> "scrobbleAccountFailed"
                    }
                    result.error(code, "Could not update the listening account", null)
                } catch (_: Exception) {
                    result.error("scrobbleAccountFailed", "Could not update the listening account", null)
                } finally {
                    authChanged.value++
                }
            }
        }
    }

    private suspend fun completeLastFm(automatic: Boolean) {
        val auth = withContext(Dispatchers.IO) { pending.read() } ?: return
        val credentials = try {
            LastFmClient().completeWebAuth(auth.apiKey, auth.sharedSecret, auth.token).getOrThrow()
        } catch (error: LastFmApiException) {
            if (error.code in setOf(4, 15)) withContext(Dispatchers.IO) { pending.clear() }
            if (automatic && error.code == 14) return
            throw error
        }
        session.library.cancelImport()
        settings.setLastFmCredentials(auth.apiKey, auth.sharedSecret, credentials.username,
            credentials.sessionKey, resetLoveOnAccountChange = true)
        withContext(Dispatchers.IO) { pending.clear() }
    }

    private suspend fun setLastFmOption(key: String, enabled: Boolean) {
        if (key == "enabled") {
            if (!enabled) session.library.cancelImport()
            settings.setLastFmEnabled(enabled)
            return
        }
        val prefs = settings.appSettings.first()
        val current = prefs.lastFmOptions
        val next = when (key) {
            "nowPlaying" -> current.copy(nowPlayingEnabled = enabled)
            "scrobble" -> current.copy(scrobbleEnabled = enabled)
            "loveSync" -> {
                check(!enabled || prefs.lastFmEnabled && prefs.lastFmCredentialsOrNull() != null)
                current.copy(loveSyncEnabled = enabled)
            }
            else -> throw IllegalArgumentException("Unknown Last.fm option")
        }
        settings.setLastFmOptions(next)
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        onCancel(null)
        val authorizing = authChanged.map {
            withContext(Dispatchers.IO) {
                try {
                    pending.read() != null
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) { false }
            }
        }
        val lastFm = combine(session.lastFm.activity, session.lastFm.uiState,
            session.library.importStatus, session.library.loveStatus) { activity, ui, imported, love ->
            mapOf(
                "queued" to ui.pendingCount, "reportFailed" to (ui.lastError != null),
                "lastNowPlaying" to activity.lastNowPlayingAt, "lastScrobble" to activity.lastScrobbleAt,
                "trackTitle" to activity.title, "trackArtist" to activity.artist,
                "playedSeconds" to activity.playedSeconds, "thresholdSeconds" to activity.thresholdSeconds,
                "scrobbled" to activity.scrobbled,
                "importPhase" to imported.phase.name.lowercase(), "importingPlayCounts" to imported.importingPlayCounts,
                "processed" to imported.processed, "matched" to imported.matched, "unmatched" to imported.unmatched,
                "ambiguous" to imported.ambiguous, "favoritesAdded" to imported.lovedAdded, "countsUpdated" to imported.playCountsUpdated,
                "loveScanning" to love.scanning, "loveSynced" to love.synced, "lovePending" to love.pending,
                "loveFailed" to love.failed, "loveCapacityReached" to love.capacityReached,
                "loveLastSynced" to love.lastSyncedAt,
            )
        }
        subscription = scope.launch {
            combine(settings.appSettings, authorizing, lastFm, session.listenBrainz.uiState) { prefs, pending, last, brainz ->
                mapOf(
                    "lastfm" to last + lastFmAccountStatus(prefs, pending),
                    "listenbrainz" to mapOf(
                        "connected" to (prefs.listenBrainzEnabled && !prefs.listenBrainzToken.isNullOrBlank()),
                        "username" to brainz.userName, "queued" to brainz.pendingCount,
                    ),
                )
            }.collect(sink::success)
        }
    }

    private fun lastFmAccountStatus(prefs: EchoAppSettings, pending: Boolean): Map<String, Any?> {
        val connected = prefs.lastFmCredentialsOrNull() != null
        return mapOf(
            "enabled" to prefs.lastFmEnabled,
            "connected" to connected,
            "authorizing" to (pending && !connected),
            "username" to prefs.lastFmUsername,
            "nowPlaying" to prefs.lastFmOptions.nowPlayingEnabled,
            "scrobble" to prefs.lastFmOptions.scrobbleEnabled,
            "loveSync" to prefs.lastFmOptions.loveSyncEnabled,
        )
    }

    override fun onCancel(arguments: Any?) {
        subscription?.cancel()
        subscription = null
    }

    override fun close() {
        onCancel(null)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
    }

    private companion object {
        private var session: EchoScrobbleSession? = null

        // The same service scope counts a listen through Activity recreation.
        fun sharedSession(context: Context, settings: EchoSettingsStore): EchoScrobbleSession = synchronized(this) {
            session ?: EchoScrobbleSession(context.applicationContext, EchoPlaybackProcessRuntime.scope,
                EchoPlaybackProcessRuntime.surface).also {
                it.start(settings.appSettings)
                session = it
            }
        }
    }
}
