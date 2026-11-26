package app.echo.android

import app.echo.android.model.playback.withAudioPipeline

import app.echo.android.model.radio.EchoRadioStation

import android.app.Application
import android.content.ComponentName
import androidx.core.content.ContextCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import app.echo.android.data.EchoSavedPlaybackSession
import app.echo.android.data.EchoSettingsStore
import app.echo.android.model.error.EchoErrorLog
import app.echo.android.model.error.EchoErrorSource
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.playback.EchoAudioErrorKind
import app.echo.android.model.playback.EchoChannelBalanceState
import app.echo.android.model.playback.EchoEqualizerState
import app.echo.android.model.playback.EchoEqualizerUserPreset
import app.echo.android.model.playback.EchoPlaybackDiagnostics
import app.echo.android.model.playback.EchoPlaybackError
import app.echo.android.model.playback.EchoPlaybackState
import app.echo.android.model.playback.EchoPlaybackStatus
import app.echo.android.model.playback.EchoLinkPlaybackUri
import app.echo.android.model.playback.EchoRepeatMode
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.model.playback.EchoSleepTimerMode
import app.echo.android.model.playback.OpraEqBand
import app.echo.android.model.playback.OpraHeadphoneCorrectionPreset
import app.echo.android.model.playback.PlaybackControlsState
import app.echo.android.model.playback.PlaybackDiagnosticsState
import app.echo.android.model.playback.PlaybackMetadataState
import app.echo.android.model.playback.PlaybackPositionState
import app.echo.android.model.playback.PlaybackQueueState
import app.echo.android.model.settings.EchoEffectivePerformanceMode
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoPlaybackService
import app.echo.android.playback.EchoRemotePlaybackAuthRegistry
import app.echo.android.playback.mergePlayerQueueReplayGainUris
import app.echo.android.playback.queueRequiresJellyfinAuth
import app.echo.android.playback.queueRequiresSubsonicAuth
import app.echo.android.playback.queueRequiresWebDavAuth
import app.echo.android.playback.shouldAllowRestoredPlayWhenReady
import app.echo.android.playback.shouldApplyPendingRestorePlay
import app.echo.android.playback.EchoUsbAudioMonitor
import app.echo.android.playback.EchoUsbAudioStatus
import app.echo.android.playback.EchoUsbExclusiveApplyPolicy
import app.echo.android.playback.EchoUsbExclusiveDriverTester
import app.echo.android.playback.EchoSleepTimerPolicy
import app.echo.android.playback.nextPlayerRepeatMode
import app.echo.android.playback.asQueueEntry
import app.echo.android.playback.queueContext
import app.echo.android.playback.queueShuffleOrder
import app.echo.android.playback.toShuffleResumeBundle
import app.echo.android.playback.EchoPlaybackSessionCommands
import app.echo.android.playback.PlaybackQueueInsertPolicy
import app.echo.android.playback.PlaybackQueueReplaceIntent
import app.echo.android.playback.PlaybackSessionPolicy
import app.echo.android.playback.pendingPlayPauseShouldPlay
import app.echo.android.playback.queueHasUnresolvedEchoLinkUris
import app.echo.android.playback.shouldAbandonSavedSessionRestoreForPendingQueueReplace
import app.echo.android.playback.shouldPrepareRestoredQueue
import app.echo.android.playback.shouldAutoSkipTrack
import app.echo.android.playback.shouldMarkSavedSessionRestoreComplete
import app.echo.android.playback.shouldQueueControllerActionUntilSessionReady
import app.echo.android.playback.shouldRestoreSavedSessionBeforeFlushingPending
import app.echo.android.playback.toEchoPlaybackError
import app.echo.android.playback.toEchoPlaybackStatus
import app.echo.android.playback.toEchoRepeatMode
import app.echo.android.playback.toPlayerRepeatMode
import app.echo.android.playback.toEchoTrackRef
import app.echo.android.playback.toMediaItem
import app.echo.android.playback.toPlaybackControlsState
import app.echo.android.playback.toPlaybackDiagnosticsState
import app.echo.android.model.playback.withSoundEffectRuntime
import app.echo.android.playback.toPlaybackMetadataState
import app.echo.android.playback.playbackSessionPersistSignature
import app.echo.android.playback.toPlaybackPositionState
import app.echo.android.playback.toPlaybackQueueState
import app.echo.android.playback.withOutputRoute
import app.echo.android.playback.withUsbAudioStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.time.Duration.Companion.milliseconds

internal enum class PlaybackProgressUiVisibility {
    NowPlayingExpanded,
    MiniPlayer,
    Background,
}

@UnstableApi
@Suppress("SpellCheckingInspection")
internal class PlaybackController(
    private val application: Application,
    private val settingsStore: EchoSettingsStore,
    private val scope: CoroutineScope,
    private val onTrackChanged: (String?) -> Unit,
    private val onTrackActivated: (String) -> Unit,
) {
    private val audioPipelineState = (application as? app.echo.android.playback.EchoAudioPipelineOwner)?.audioPipelineState
        ?: app.echo.android.playback.EchoAudioPipelineState()
    private var echoLinkPlaybackResolver: (suspend (EchoTrackRef) -> EchoTrackRef)? = null
    private val _playbackStatus = MutableStateFlow(EchoPlaybackStatus())
    val playbackStatus: StateFlow<EchoPlaybackStatus> = _playbackStatus.asStateFlow()

    private val _playbackMetadata = MutableStateFlow(PlaybackMetadataState())
    val playbackMetadata: StateFlow<PlaybackMetadataState> = _playbackMetadata.asStateFlow()

    private val _playbackPosition = MutableStateFlow(PlaybackPositionState())
    val playbackPosition: StateFlow<PlaybackPositionState> = _playbackPosition.asStateFlow()

    private val _playbackControls = MutableStateFlow(PlaybackControlsState())
    val playbackControls: StateFlow<PlaybackControlsState> = _playbackControls.asStateFlow()
    private val _storageBusy = MutableStateFlow(false)
    val storageBusy: StateFlow<Boolean> = _storageBusy.asStateFlow()

    private val persistenceQueueCache = PlaybackPersistenceQueueCache()
    private val _playbackQueue = MutableStateFlow(PlaybackQueueState())
    val playbackQueue: StateFlow<PlaybackQueueState> = _playbackQueue.asStateFlow()

    private val _playbackDiagnostics = MutableStateFlow(PlaybackDiagnosticsState())
    val playbackDiagnostics: StateFlow<PlaybackDiagnosticsState> = _playbackDiagnostics.asStateFlow()

    private val equalizerController = EchoPlaybackProcessRuntime.equalizerController()
    val equalizerState: StateFlow<EchoEqualizerState> = equalizerController.state

    private val channelBalanceController = EchoPlaybackProcessRuntime.channelBalanceController()
    val channelBalanceState: StateFlow<EchoChannelBalanceState> = channelBalanceController.state

    private val usbAudioMonitor = EchoPlaybackProcessRuntime.usbAudioMonitor(application)
    private val outputRouteMonitor = EchoPlaybackProcessRuntime.outputRouteMonitor(application)
    private val enginePolicy = EchoPlaybackProcessRuntime.enginePolicy(application)
    private val usbExclusiveDriverTester = EchoUsbExclusiveDriverTester(application)
    private var controller: MediaController? = null
    private var controllerConnectionCancel: (() -> Unit)? = null
    private var controllerSetupJob: Job? = null
    private var controllerRetryJob: Job? = null
    private var controllerGeneration = 0L
    private var disconnectionRecoveryAttempts = 0
    private var cleared = false
    private var progressJob: Job? = null
    private var progressUpdateIntervalMs: Long? = MINI_PLAYER_PROGRESS_INTERVAL_MS
    private var usbAudioJob: Job? = null
    private var sleepTimerJob: Job? = null
    private var usbTransitionJob: Job? = null
    private val pendingControllerActions = PendingControllerActions()
    private var replayGainJob: Job? = null
    private var lastTrackId: String? = null
    private var lastActivatedTrackId: String? = null
    private var activeReplayGainTrackId: String? = null
    private var activeReplayGainTrackGainDb: Float? = null
    private var replayGainEnabled: Boolean = EchoPlaybackProcessRuntime.replayGainEnabled
    private var replayGainPreampDb: Float = EchoPlaybackProcessRuntime.replayGainPreampDb
    private var restoredPlaybackSession = false
    private var restoreCompleted = false
    private var sessionReadyForCommands = false
    private var consecutiveErrorSkips = 0
    private var stickyPlaybackError: EchoPlaybackError? = null
    private var stickyErrorMediaId: String? = null
    private var stickyErrorAutoSkipped = false
    private var lastPersistedSessionSignature: String? = null
    private var lastPersistedPositionBucket: Long = -1L
    private var pendingPersistSessionSignature: String? = null
    private var pendingPersistPositionBucket: Long? = null
    private var pendingRestorePlayUntilWebDavAuth = false
    private var pendingRestoreQueueUris: List<String> = emptyList()
    private var persistenceGeneration = 0L
    private var persistenceJob: Job? = null
    private val sampleRatesByMediaId = mutableMapOf<String, Int?>()
    private val replayGainUrisByMediaId = mutableMapOf<String, String>()


    val currentTrackId: String?
        get() = _playbackMetadata.value.track?.id

    init {
        startUsbAudioUpdates()
        connectController()
    }

    fun setEchoLinkPlaybackResolver(
        resolver: suspend (EchoTrackRef) -> EchoTrackRef,
    ) {
        echoLinkPlaybackResolver = resolver
        EchoPlaybackProcessRuntime.setStreamResolver { mediaId, uri ->
            resolver(
                EchoTrackRef(
                    id = mediaId,
                    uri = uri,
                    title = "",
                    artist = "",
                ),
            ).uri.takeIf { it.isNotBlank() }
        }
        scope.launch { EchoPlaybackProcessRuntime.reResolveBoundPlayerQueue() }
    }

    fun notifyEchoLinkEndpointReady() {
        scope.launch {
            EchoPlaybackProcessRuntime.enginePolicyOrNull()?.resetEchoLinkStreamRefresh()
            EchoPlaybackProcessRuntime.reResolveBoundPlayerQueue()
            notifyRemotePlaybackAuthReady()
        }
    }

    fun playWhenReadyAfterRestore() {
        withController(playWhenReady = true) { recoverAndPlay() }
    }

    fun isUsbExclusiveEnabled(): Boolean = usbAudioMonitor.status.value.exclusiveEnabled

    fun setUsbBitPerfectEnabled(enabled: Boolean) {
        EchoPlaybackProcessRuntime.setUsbBitPerfectEnabled(enabled)
    }

    fun setUsbExclusiveEnabled(enabled: Boolean) =
        setUsbOutputMode(enabled, enabled && EchoPlaybackProcessRuntime.usbBitPerfectEnabled)

    fun setUsbOutputOptions(options: app.echo.android.model.playback.EchoUsbOutputOptions) =
        EchoPlaybackProcessRuntime.setUsbOutputOptions(options)

    fun setUsbOutputMode(exclusive: Boolean, strict: Boolean) {
        usbAudioMonitor.setExclusiveEnabled(exclusive)
        EchoPlaybackProcessRuntime.setUsbOutputMode(exclusive, strict)
        if (exclusive && !strict) {
            usbAudioMonitor.prepareForTrack(_playbackDiagnostics.value.diagnostics.sampleRateHz)
        }
    }

    fun setEqualizerConfig(
        enabled: Boolean,
        presetId: String,
        gainsDb: List<Float>,
        preampDb: Float = 0f,
        filters: List<OpraEqBand> = emptyList(),
        sourceLabel: String? = null,
    ) {
        equalizerController.setConfig(
            enabled = enabled,
            presetId = presetId,
            gainsDb = gainsDb,
            preampDb = preampDb,
            filters = filters,
            sourceLabel = sourceLabel,
        )
    }

    fun setEqualizerPreamp(gainDb: Float) = equalizerController.setPreamp(gainDb)

    fun setEqualizerEnabled(enabled: Boolean) {
        equalizerController.setEnabled(enabled)
    }

    fun setEqualizerPreset(presetId: String) {
        equalizerController.setPreset(presetId)
    }

    fun resetEqualizer() {
        equalizerController.reset()
    }

    fun setChannelBalance(state: EchoChannelBalanceState) {
        channelBalanceController.setState(state)
    }

    fun resetChannelBalance() {
        channelBalanceController.reset()
    }

    fun invalidateReplayGain(trackId: String) {
        enginePolicy.invalidateReplayGain(trackId)
    }

    fun applyEqualizerUserPreset(preset: EchoEqualizerUserPreset): Boolean =
        equalizerController.applyUserPreset(preset)

    fun applyOpraPreset(preset: OpraHeadphoneCorrectionPreset): List<Float> =
        equalizerController.applyOpraPreset(preset)

    fun testUsbExclusiveDriver(): String {
        val playingToUsb = _playbackControls.value.isPlaying ||
            _playbackDiagnostics.value.diagnostics.usbExclusiveStreaming ||
            _playbackControls.value.state in listOf(EchoPlaybackState.Loading, EchoPlaybackState.Seeking, EchoPlaybackState.Buffering)
        if (!PlaybackSessionPolicy.shouldClaimUsbInterfaceForDriverTest(playingToUsb)) {
            return "Skipped: stop playback before claiming the USB interface"
        }
        val options = EchoPlaybackProcessRuntime.usbOutputOptions.let {
            if (EchoPlaybackProcessRuntime.usbBitPerfectEnabled) it.copy(sampleRateHz = 0, bitDepth = 0, channelCount = 0)
            else it
        }
        return usbExclusiveDriverTester.testOpen(_playbackDiagnostics.value.diagnostics, options)
    }

    fun play(track: EchoTrack) {
        resetStickyPlaybackError()
        enginePolicy.replaceQueueLookups(listOf(track))
        usbAudioMonitor.prepareForTrack(track.sampleRateHz)
        withController(replacesQueue = true) {
            replaceQueueLookups(listOf(track))
            shuffleModeEnabled = PlaybackSessionPolicy.shuffleEnabledForQueueReplace(
                PlaybackQueueReplaceIntent.PlayAll,
            )
            repeatMode = PlaybackSessionPolicy.repeatModeForQueueReplace(
                PlaybackQueueReplaceIntent.PlayAll,
            ).toPlayerRepeatMode()
            setMediaItem(track.toMediaItem().asQueueEntry(source = track.album))
            prepare()
            play()
        }
    }

    fun playAt(track: EchoTrack, positionMs: Long) {
        resetStickyPlaybackError()
        enginePolicy.replaceQueueLookups(listOf(track))
        usbAudioMonitor.prepareForTrack(track.sampleRateHz)
        withController(replacesQueue = true) {
            replaceQueueLookups(listOf(track))
            setMediaItems(listOf(track.toMediaItem().asQueueEntry(source = track.album)), 0, positionMs.coerceAtLeast(0))
            prepare(); play()
        }
    }

    fun playNext(track: EchoTrack) = addNextUp(track, first = true)

    fun addNextUp(track: EchoTrack, first: Boolean = false) {
        resetStickyPlaybackError()
        withController {
            enginePolicy.mergeQueueLookups(track)
            sendCustomCommand(EchoPlaybackSessionCommands.addNextUp, android.os.Bundle().apply {
                putBundle("item", track.toMediaItem().toBundleIncludeLocalConfiguration())
                putBoolean("first", first)
            })
        }
    }

    fun clearNextUp() {
        withController { sendCustomCommand(EchoPlaybackSessionCommands.clearNextUp, android.os.Bundle.EMPTY) }
    }

    fun enqueue(track: EchoTrack) {
        val queueIds = currentQueueIds()
        if (PlaybackQueueInsertPolicy.shouldReplaceQueue(queueIds.size)) {
            play(track)
            return
        }
        if (PlaybackQueueInsertPolicy.shouldSkipEnqueue(queueIds, track.id)) return
        insertTrack(track, queueIds.size)
    }

    suspend fun prepareQueueItems(queue: List<EchoTrack>, source: String?): List<MediaItem> =
        withContext(Dispatchers.Default) { queue.map { it.toMediaItem().asQueueEntry(source = source) } }

    fun enqueuePlaylist(queue: List<EchoTrack>, items: List<MediaItem>, onApplied: () -> Unit) {
        resetStickyPlaybackError()
        withController {
            if (mediaItemCount == 0) {
                usbAudioMonitor.prepareForTrack(queue.first().sampleRateHz)
                startQueue(queue, items, 0, 0L, PlaybackQueueReplaceIntent.PlayAll)
            } else {
                queue.forEach(enginePolicy::mergeQueueLookups)
                addMediaItems(items)
                updatePlaybackCore(this)
            }
            onApplied()
        }
    }

    private fun currentQueueIds(): List<String> {
        val mediaController = controller
        if (mediaController != null) {
            return (0 until mediaController.mediaItemCount).map { index ->
                mediaController.getMediaItemAt(index).mediaId
            }
        }
        return _playbackQueue.value.items.map { it.id }
    }

    private fun insertTrack(track: EchoTrack, index: Int) {
        resetStickyPlaybackError()
        withController {
            enginePolicy.mergeQueueLookups(track)
            val insertAt = index.coerceIn(0, mediaItemCount)
            addMediaItem(insertAt, track.toMediaItem().asQueueEntry(source = currentMediaItem?.queueContext()?.source))
            updatePlaybackCore(this)
        }
    }

    fun playAlbumQueue(
        queue: List<EchoTrack>,
        startIndex: Int,
        intent: PlaybackQueueReplaceIntent = PlaybackQueueReplaceIntent.PlayAll,
    ) {
        if (queue.isEmpty()) return
        val safeStartIndex = startIndex.coerceIn(queue.indices)
        resetStickyPlaybackError()
        val source = queue.first().album
        val items = ArrayList(queue.map { it.toMediaItem().asQueueEntry(source = source).toBundleIncludeLocalConfiguration() })
        usbAudioMonitor.prepareForTrack(queue[safeStartIndex].sampleRateHz)
        withController(replacesQueue = true) {
            queue.forEach { track ->
                sampleRatesByMediaId[track.id] = track.sampleRateHz
                replayGainUrisByMediaId[track.id] = track.uri
                enginePolicy.mergeQueueLookups(track)
            }
            sendCustomCommand(EchoPlaybackSessionCommands.playAlbum, android.os.Bundle().apply {
                putParcelableArrayList("items", items)
                putInt("startIndex", safeStartIndex)
                putBoolean("shuffle", PlaybackSessionPolicy.shuffleEnabledForQueueReplace(intent))
            })
        }
    }

    fun playQueue(
        queue: List<EchoTrack>,
        startIndex: Int,
        intent: PlaybackQueueReplaceIntent = PlaybackQueueReplaceIntent.PlayAll,
        source: String? = queue.firstOrNull()?.album?.takeIf { album -> queue.all { it.album == album } },
        startPositionMs: Long = 0L,
        items: List<MediaItem> = queue.map { it.toMediaItem().asQueueEntry(source = source) },
        loadNextLibraryPage: (suspend () -> app.echo.android.playback.EchoLibraryQueuePage)? = null,
    ) {
        if (queue.isEmpty()) return
        val safeStartIndex = startIndex.coerceIn(0, queue.lastIndex)
        resetStickyPlaybackError()
        usbAudioMonitor.prepareForTrack(queue[safeStartIndex].sampleRateHz)
        withController(replacesQueue = true) {
            startQueue(queue, items, safeStartIndex, startPositionMs, intent, loadNextLibraryPage)
        }
    }

    private fun MediaController.startQueue(
        queue: List<EchoTrack>,
        items: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
        intent: PlaybackQueueReplaceIntent,
        loadNextLibraryPage: (suspend () -> app.echo.android.playback.EchoLibraryQueuePage)? = null,
    ) {
        replaceQueueLookups(queue)
        enginePolicy.replaceQueueLookups(queue)
        shuffleModeEnabled = PlaybackSessionPolicy.shuffleEnabledForQueueReplace(intent)
        repeatMode = PlaybackSessionPolicy.repeatModeForQueueReplace(intent).toPlayerRepeatMode()
        setMediaItems(items, startIndex, startPositionMs.coerceAtLeast(0L))
        loadNextLibraryPage?.let { enginePolicy.continueLibraryQueue(items, it) }
        prepare()
        play()
    }

    fun pause() {
        withController(playWhenReady = false) { pause() }
    }

    private var fileWriteResume: (() -> Unit)? = null
    private var controllerActionRevision = 0L

    fun releaseCurrentItemForFileWrite(trackId: String): Boolean {
        if (currentTrackId != trackId) return false
        val mediaController = controller ?: return false
        if (shouldQueueControllerActionUntilSessionReady(sessionReadyForCommands)) return false
        val itemIndex = mediaController.currentMediaItemIndex
        val item = mediaController.currentMediaItem
        val positionMs = mediaController.currentPosition.coerceAtLeast(0L)
        val resumePlayback = mediaController.playWhenReady
        val revision = controllerActionRevision
        fileWriteResume = {
            if (controller === mediaController && currentTrackId == trackId &&
                mediaController.currentMediaItemIndex == itemIndex && mediaController.currentMediaItem == item &&
                mediaController.playbackState == Player.STATE_IDLE && controllerActionRevision == revision
            ) {
                mediaController.seekTo(positionMs)
                mediaController.prepare()
                mediaController.playWhenReady = resumePlayback
                updatePlaybackCore(mediaController)
            }
        }
        mediaController.pause()
        mediaController.stop()
        updatePlaybackCore(mediaController)
        return true
    }

    fun prepareAfterFileWrite(trackId: String) {
        val resume = fileWriteResume
        fileWriteResume = null
        if (currentTrackId == trackId) resume?.invoke()
    }

    fun playPause() {
        val playWhenReady = pendingControllerActions.playWhenReady ?: EchoPlaybackProcessRuntime.manualPlayIntent ?: controller
            ?.takeIf { it.isConnected && !shouldQueueControllerActionUntilSessionReady(sessionReadyForCommands) }
            ?.playWhenReady
            ?: (_playbackControls.value.isPlaying ||
                _playbackControls.value.state == EchoPlaybackState.Buffering)
        val shouldPlay = pendingPlayPauseShouldPlay(playWhenReady)
        withController(playWhenReady = shouldPlay) {
            if (shouldPlay) {
                recoverAndPlay()
            } else {
                pause()
            }
        }
    }

    fun retryPlayback(expectedEntryId: String? = null) {
        withController(playWhenReady = true) {
            if (mediaItemCount > 0 && (expectedEntryId == null || currentMediaItem?.queueContext()?.entryId == expectedEntryId)) {
                recoverAndPlay()
            }
        }
    }

    fun seekTo(positionMs: Long) {
        withController(changesPlaybackIntent = true) {
            if (EchoRadioStation.isRadio(currentMediaItem?.mediaId)) return@withController
            val recover = PlaybackSessionPolicy.shouldPrepareBeforePlay(
                hasPlayerError = playerError != null,
                playbackStateIdle = playbackState == Player.STATE_IDLE,
            )
            if (recover) {
                prepare()
            }
            seekTo(positionMs)
            if (recover) {
                play()
            }
            updatePlaybackPosition(this)
            persistPlaybackSession(persistBecauseOfSeek = true)
        }
    }

    fun currentPositionMs(): Long = controller?.currentPosition?.coerceAtLeast(0L)
        ?: _playbackPosition.value.positionMs

    suspend fun setAbLoop(trackId: String?, startMs: Long, endMs: Long, startPlayback: Boolean = false): Boolean {
        val live = controller ?: return false
        val args = android.os.Bundle().apply {
            putString("trackId", trackId); putLong("startMs", startMs); putLong("endMs", endMs)
            putBoolean(EchoPlaybackSessionCommands.AB_LOOP_PLAY_NOW, startPlayback)
        }
        val future = live.sendCustomCommand(EchoPlaybackSessionCommands.setAbLoop, args)
        return kotlinx.coroutines.suspendCancellableCoroutine { continuation ->
            future.addListener({
                if (continuation.isActive) continuation.resumeWith(Result.success(runCatching {
                    future.get().resultCode == androidx.media3.session.SessionResult.RESULT_SUCCESS
                }.getOrDefault(false)))
            }, ContextCompat.getMainExecutor(application))
            continuation.invokeOnCancellation { future.cancel(false) }
        }
    }

    fun setProgressUpdatePolicy(
        effectivePerformanceMode: EchoEffectivePerformanceMode,
        uiVisibility: PlaybackProgressUiVisibility,
    ) {
        val nextInterval = resolveProgressUpdateIntervalMs(effectivePerformanceMode, uiVisibility)
        if (progressUpdateIntervalMs == nextInterval) return
        progressUpdateIntervalMs = nextInterval
        controller?.let(::updatePlaybackPosition)
        startProgressUpdates()
    }

    fun skipNext() {
        resetStickyPlaybackError()
        withController(changesPlaybackIntent = true) {
            seekToNextMediaItem()
            recoverAfterSkip()
        }
    }

    fun skipPrevious() {
        resetStickyPlaybackError()
        withController(changesPlaybackIntent = true) {
            seekToPrevious()
            recoverAfterSkip()
        }
    }

    fun playQueueItem(entryId: String) = editQueue("play", entryId)

    fun removeQueueItem(entryId: String) = editQueue("remove", entryId)

    fun removeHiddenTracks(ids: Set<String>) {
        ids.chunked(64).forEach { batch -> withController(changesPlaybackIntent = true) {
            sendCustomCommand(EchoPlaybackSessionCommands.editQueue, android.os.Bundle().apply {
                putString("action", EchoPlaybackSessionCommands.EDIT_REMOVE_HIDDEN_TRACKS)
                putStringArrayList("trackIds", ArrayList(batch))
            })
        } }
    }

    fun moveQueueItem(fromEntryId: String, toEntryId: String) = editQueue("move", fromEntryId, toEntryId)

    private fun editQueue(action: String, entry: String, target: String? = null) {
        resetStickyPlaybackError()
        withController(changesPlaybackIntent = true) {
            sendCustomCommand(EchoPlaybackSessionCommands.editQueue, android.os.Bundle().apply {
                putString("action", action)
                putString("entry", entry)
                putString("target", target)
            })
        }
    }

    fun clearQueue() {
        resetStickyPlaybackError()
        withController(changesPlaybackIntent = true) {
            if (mediaItemCount <= 0) return@withController
            removeMediaItems(0, mediaItemCount)
            replaceQueueLookups(emptyList())
            updatePlaybackCore(this)
        }
    }

    fun removeDeletedFiles(uris: Set<String>) {
        if (uris.isEmpty()) return
        require(uris.size <= 200)
        // Queue the receipt behind saved-session restoration when reconnecting to the service.
        withController(changesPlaybackIntent = true) {
            sendCustomCommand(EchoPlaybackSessionCommands.editQueue, android.os.Bundle().apply {
                putString("action", EchoPlaybackSessionCommands.EDIT_REMOVE_DELETED_FILES)
                putStringArrayList("uris", ArrayList(uris))
            })
        }
    }

    fun setRepeatMode(mode: EchoRepeatMode) {
        withController {
            repeatMode = when (mode) {
                EchoRepeatMode.Off -> Player.REPEAT_MODE_OFF
                EchoRepeatMode.All -> Player.REPEAT_MODE_ALL
                EchoRepeatMode.One -> Player.REPEAT_MODE_ONE
            }
            updatePlaybackCore(this, remapQueue = false)
        }
    }

    fun cycleRepeatMode() {
        withController {
            repeatMode = nextPlayerRepeatMode(repeatMode)
            updatePlaybackCore(this, remapQueue = false)
        }
    }

    fun toggleShuffle() {
        withController {
            shuffleModeEnabled = !shuffleModeEnabled
            updatePlaybackCore(this)
        }
    }

    fun setPlaybackMode(repeat: EchoRepeatMode, shuffle: Boolean) {
        withController {
            val targetRepeatMode = repeat.toPlayerRepeatMode()
            val shuffleChanged = shuffleModeEnabled != shuffle
            if (!shuffleChanged && repeatMode == targetRepeatMode) return@withController

            if (shuffleChanged) shuffleModeEnabled = shuffle
            if (repeatMode != targetRepeatMode) repeatMode = targetRepeatMode
            updatePlaybackCore(this, remapQueue = shuffleChanged)
        }
    }

    fun setPlaybackSpeed(speed: Float, nightcore: Boolean) {
        val safeSpeed = speed.coerceIn(MIN_PLAYBACK_SPEED, MAX_PLAYBACK_SPEED)
        val pitch = if (nightcore) safeSpeed else 1f
        withController {
            setPlaybackParameters(PlaybackParameters(safeSpeed, pitch))
            updatePlaybackCore(this, remapQueue = false)
        }
    }

    fun setSleepTimer(minutes: Int) {
        if (minutes <= 0) {
            cancelSleepTimer()
            return
        }
        EchoPlaybackProcessRuntime.setSleepTimerMinutes(minutes, MAX_SLEEP_TIMER_MINUTES)
        enginePolicy.applyReplayGain()
        updatePlaybackStatusOptions()
        startSleepTimerUiUpdates()
    }

    fun setSleepTimerEndOfTrack() {
        EchoPlaybackProcessRuntime.setSleepTimerEndOfTrack()
        enginePolicy.applyReplayGain()
        updatePlaybackStatusOptions()
        startSleepTimerUiUpdates()
    }

    fun cancelSleepTimer() {
        EchoPlaybackProcessRuntime.cancelSleepTimer()
        sleepTimerJob?.cancel()
        sleepTimerJob = null
        enginePolicy.applyReplayGain()
        updatePlaybackStatusOptions()
    }

    fun setReplayGain(enabled: Boolean, preampDb: Float = replayGainPreampDb) {
        replayGainEnabled = enabled
        replayGainPreampDb = app.echo.android.model.playback.normalizeReplayGainPreampDb(preampDb)
        EchoPlaybackProcessRuntime.setReplayGain(replayGainEnabled, replayGainPreampDb)
        activeReplayGainTrackGainDb = enginePolicy.activeReplayGainTrackGainDb
        updatePlaybackStatusOptions()
    }

    fun setReplayGainMode(mode: app.echo.android.model.playback.EchoReplayGainMode) {
        EchoPlaybackProcessRuntime.setReplayGainMode(mode)
        activeReplayGainTrackGainDb = enginePolicy.activeReplayGainTrackGainDb
        updatePlaybackStatusOptions()
    }

    fun adjustReplayGainPreamp(deltaDb: Float) {
        setReplayGain(enabled = true, preampDb = replayGainPreampDb + deltaDb)
    }

    fun notifyRemotePlaybackAuthReady() {
        EchoPlaybackProcessRuntime.notifyRemoteAuthReady()
        if (!pendingRestorePlayUntilWebDavAuth || !EchoPlaybackProcessRuntime.canContinueAudioInteraction()) return
        val uris = pendingRestoreQueueUris.ifEmpty { currentQueueUris() }
        val requiresWebDavAuth = queueRequiresWebDavAuth(uris)
        val webDavAuthReady = EchoRemotePlaybackAuthRegistry.isWebDavAuthReadyForUris(uris)
        val requiresSubsonicAuth = queueRequiresSubsonicAuth(uris)
        val subsonicAuthReady = EchoRemotePlaybackAuthRegistry.isSubsonicAuthReadyForUris(uris)
        val requiresJellyfinAuth = queueRequiresJellyfinAuth(uris)
        val jellyfinAuthReady = EchoRemotePlaybackAuthRegistry.isJellyfinAuthReadyForUris(uris)
        if (
            !shouldApplyPendingRestorePlay(
                pendingRestorePlayUntilAuth = true,
                queueRequiresWebDavAuth = requiresWebDavAuth,
                webDavAuthReady = webDavAuthReady,
                queueRequiresSubsonicAuth = requiresSubsonicAuth,
                subsonicAuthReady = subsonicAuthReady,
                queueRequiresJellyfinAuth = requiresJellyfinAuth,
                jellyfinAuthReady = jellyfinAuthReady,
            )
        ) {
            return
        }
        pendingRestorePlayUntilWebDavAuth = false
        pendingRestoreQueueUris = emptyList()
        withController(playWhenReady = true) { recoverAndPlay() }
    }

    fun cyclePlayMode() {
        withController {
            shuffleModeEnabled = false
            repeatMode = if (repeatMode == Player.REPEAT_MODE_ONE) {
                Player.REPEAT_MODE_OFF
            } else {
                Player.REPEAT_MODE_ONE
            }
            updatePlaybackCore(this, remapQueue = false)
        }
    }

    fun enableShuffle() {
        withController {
            shuffleModeEnabled = true
            updatePlaybackCore(this)
        }
    }

    fun clear() {
        if (cleared) return
        fileWriteResume = null
        persistPlaybackSession(force = true)
        cleared = true
        controllerGeneration += 1
        controllerConnectionCancel?.invoke()
        controllerConnectionCancel = null
        controllerSetupJob?.cancel()
        controllerRetryJob?.cancel()
        pendingControllerActions.clear()
        sessionReadyForCommands = false
        progressJob?.cancel()
        usbAudioJob?.cancel()
        sleepTimerJob?.cancel()
        usbTransitionJob?.cancel()
        replayGainJob?.cancel()
        controller?.let { mediaController ->
            mediaController.removeListener(playerListener)
            startDetachedSessionPersistence(mediaController)
        }
        controller = null
        persistenceQueueCache.invalidate()
    }

    private fun connectController(attempt: Int = 0) {
        if (cleared) return
        val generation = ++controllerGeneration
        val token = SessionToken(application, ComponentName(application, EchoPlaybackService::class.java))
        val future = MediaController.Builder(application, token)
            .setListener(object : MediaController.Listener {
                override fun onDisconnected(controller: MediaController) {
                    handleControllerDisconnected(controller, generation)
                }
            })
            .buildAsync()
        controllerConnectionCancel = { MediaController.releaseFuture(future) }
        future.addListener(
            {
                if (generation == controllerGeneration) {
                    controllerConnectionCancel = null
                }
                runCatching {
                    future.get()
                }.onSuccess success@{ mediaController ->
                    if (cleared || generation != controllerGeneration) {
                        runCatching { mediaController.release() }
                        return@success
                    }
                    if (!mediaController.isConnected) {
                        mediaController.release()
                        handleControllerConnectionFailure(generation, attempt)
                        return@success
                    }
                    sessionReadyForCommands = false
                    controller = mediaController
                    mediaController.addListener(playerListener)
                    EchoPlaybackProcessRuntime.bindPlayer(mediaController)
                    controllerSetupJob?.cancel()
                    controllerSetupJob = scope.launch {
                        if (cleared || controller !== mediaController || !mediaController.isConnected) return@launch
                        val pendingReplacesQueue = pendingControllerActions.map { it.replacesQueue }
                        if (shouldRestoreSavedSessionBeforeFlushingPending(pendingReplacesQueue)) {
                            restorePlaybackSessionIfNeeded(mediaController)
                        } else {
                            restoredPlaybackSession = true
                        }
                        mergeReplayGainLookupsFromPlayer(mediaController)
                        if (cleared || controller !== mediaController || !mediaController.isConnected) return@launch
                        flushPendingControllerActions(mediaController)
                        if (cleared || controller !== mediaController || !mediaController.isConnected) return@launch
                        sessionReadyForCommands = true
                        flushPendingControllerActions(mediaController)
                        if (restoredPlaybackSession) {
                            restoreCompleted = shouldMarkSavedSessionRestoreComplete(sessionLoadFailed = false)
                        }
                        enginePolicy.applyReplayGain()
                        updatePlaybackCore(mediaController)
                        startProgressUpdates()
                        if (EchoPlaybackProcessRuntime.sleepTimerEndTimeEpochMs != null) {
                            startSleepTimerUiUpdates()
                        }
                    }
                }.onFailure {
                    handleControllerConnectionFailure(generation, attempt)
                }
            },
            ContextCompat.getMainExecutor(application),
        )
    }

    private fun handleControllerConnectionFailure(generation: Long, attempt: Int) {
        if (cleared || generation != controllerGeneration) return
        if (attempt < CONTROLLER_CONNECT_MAX_RETRIES) {
            controllerRetryJob?.cancel()
            controllerRetryJob = scope.launch {
                delay(CONTROLLER_CONNECT_RETRY_MS * (attempt + 1))
                if (!cleared && generation == controllerGeneration) connectController(attempt + 1)
            }
            return
        }
        reportControllerConnectionFailure()
    }

    private fun reportControllerConnectionFailure() {
        val diagnostics = EchoPlaybackDiagnostics(
            lastError = EchoPlaybackError(
                kind = EchoAudioErrorKind.Unknown,
                message = "Media controller connection failed.",
                recoverable = true,
            ),
        )
        EchoErrorLog.record(EchoErrorSource.Playback, "Media controller connection failed.")
        updateState(_playbackDiagnostics, PlaybackDiagnosticsState(diagnostics, diagnostics.lastError))
        updateState(_playbackControls, PlaybackControlsState(state = EchoPlaybackState.Error))
        _storageBusy.value = false
        updateState(
            _playbackStatus,
            EchoPlaybackStatus(state = EchoPlaybackState.Error, diagnostics = diagnostics).withPlaybackOptions(),
        )
    }

    private fun handleControllerDisconnected(disconnected: MediaController, generation: Long) {
        if (cleared || generation != controllerGeneration || controller !== disconnected) return
        controller = null
        persistenceQueueCache.invalidate()
        controllerGeneration += 1
        sessionReadyForCommands = false
        restoredPlaybackSession = false
        restoreCompleted = false
        controllerSetupJob?.cancel()
        controllerSetupJob = null
        progressJob?.cancel()
        progressJob = null
        disconnected.removeListener(playerListener)
        disconnected.release()
        // Event-driven recovery has a finite budget; a later user command can retry.
        if (disconnectionRecoveryAttempts >= CONTROLLER_CONNECT_MAX_RETRIES) {
            reportControllerConnectionFailure()
            return
        }
        disconnectionRecoveryAttempts += 1
        controllerRetryJob?.cancel()
        controllerRetryJob = scope.launch {
            delay(CONTROLLER_CONNECT_RETRY_MS * disconnectionRecoveryAttempts)
            if (!cleared && controller == null) connectController()
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) {
            if (events.contains(Player.EVENT_TIMELINE_CHANGED)) persistenceQueueCache.invalidate()
            if (events.containsAny(*PlaybackCoreEvents)) {
                updatePlaybackCore(
                    player = player,
                    remapQueue = PlaybackSessionPolicy.shouldRemapFullQueue(
                        timelineChanged = events.contains(Player.EVENT_TIMELINE_CHANGED),
                        mediaItemTransitioned = events.contains(Player.EVENT_MEDIA_ITEM_TRANSITION),
                        isPlayingChanged = events.contains(Player.EVENT_IS_PLAYING_CHANGED),
                        tracksChanged = events.contains(Player.EVENT_TRACKS_CHANGED),
                        playWhenReadyChanged = events.contains(Player.EVENT_PLAY_WHEN_READY_CHANGED),
                    ) || events.containsAny(Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED, Player.EVENT_REPEAT_MODE_CHANGED),
                )
                if (events.contains(Player.EVENT_POSITION_DISCONTINUITY)) {
                    persistPlaybackSession(persistBecauseOfSeek = true)
                }
            } else if (events.contains(Player.EVENT_POSITION_DISCONTINUITY)) {
                updatePlaybackPosition(player)
                persistPlaybackSession(persistBecauseOfSeek = true)
            }
        }

        override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
            val player = controller ?: return
            val mapped = error.toEchoPlaybackError()
            stickyPlaybackError = mapped
            stickyErrorMediaId = player.currentMediaItem?.mediaId
            stickyErrorAutoSkipped = !EchoPlaybackProcessRuntime.usbBitPerfectEnabled && mapped.shouldAutoSkipTrack()
            updatePlaybackCore(player, mapped)
        }
    }

    private fun startProgressUpdates() {
        progressJob?.cancel()
        val intervalMs = progressUpdateIntervalMs ?: return
        val mediaController = controller ?: return
        var elapsedSincePersistMs = 0L
        progressJob = scope.launch {
            while (isActive && !cleared && controller === mediaController) {
                // 暂停时位置不变(seek 由 POSITION_DISCONTINUITY 事件更新),跳过空转 tick
                if (mediaController.isPlaying) {
                    updatePlaybackPosition(mediaController)
                    elapsedSincePersistMs += intervalMs
                    if (elapsedSincePersistMs >= PERSIST_POSITION_BUCKET_MS) {
                        elapsedSincePersistMs = 0L
                        persistPlaybackSession()
                    }
                }
                delay(intervalMs.milliseconds)
            }
        }
    }

    private fun startUsbAudioUpdates() {
        usbAudioJob?.cancel()
        usbAudioJob = scope.launch {
            launch { EchoPlaybackProcessRuntime.autoMixStatus.collect { updatePlaybackStatusOptions() } }
            launch { app.echo.android.playback.EchoSoundEffectRuntime.status.collect { updateUsbDiagnostics(usbAudioMonitor.status.value) } }
            launch { audioPipelineState.diagnostics.collect { updateUsbDiagnostics(usbAudioMonitor.status.value) } }
            launch {
                EchoPlaybackProcessRuntime.bitPerfectStates.collect {
                    updateUsbDiagnostics(usbAudioMonitor.status.value)
                }
            }
            launch {
                outputRouteMonitor.route.collect {
                    updateUsbDiagnostics(usbAudioMonitor.status.value)
                }
            }
            var previous = usbAudioMonitor.status.value
            usbAudioMonitor.status.collect { status ->
                if (
                    EchoUsbExclusiveApplyPolicy.shouldRebuildSinkAfterUsbRouteChange(
                        exclusiveEnabled = status.exclusiveEnabled,
                        wasConnected = previous.connected,
                        isConnected = status.connected,
                        previouslyGranted = previous.hostPermissionGranted,
                        currentlyGranted = status.hostPermissionGranted,
                        previousDeviceName = previous.hostDeviceName,
                        currentDeviceName = status.hostDeviceName,
                    )
                ) {
                    usbAudioMonitor.prepareForTrack(_playbackDiagnostics.value.diagnostics.sampleRateHz)
                    EchoPlaybackProcessRuntime.reconfigureAudioPipeline(forceSinkReset = true)
                }
                previous = status
                updateUsbDiagnostics(status)
            }
        }
    }

    private fun updatePlaybackCore(
        player: Player,
        playbackError: EchoPlaybackError? = null,
        remapQueue: Boolean = true,
    ) {
        val metadata = player.toPlaybackMetadataState()
        val activePlaybackError = playbackError ?: player.playerError?.toEchoPlaybackError()
        val controls = player.toPlaybackControlsState().let { state ->
            if (activePlaybackError == null) {
                state
            } else {
                state.copy(
                    state = EchoPlaybackState.Error,
                    isPlaying = false,
                )
            }
        }
        if (playbackError != null) {
            stickyPlaybackError = playbackError
            stickyErrorMediaId = metadata.mediaId ?: stickyErrorMediaId
        } else if (
            controls.isPlaying &&
            activePlaybackError == null
        ) {
            resetStickyPlaybackError()
        }
        val displayedError = activePlaybackError ?: stickyPlaybackError
        val sourceSampleRateHz = metadata.mediaId?.let(sampleRatesByMediaId::get) ?: metadata.track?.sampleRateHz
        val diagnostics = player.toPlaybackDiagnosticsState(
            usbAudioStatus = usbAudioMonitor.status.value,
            sourceSampleRateHz = sourceSampleRateHz,
            outputRoute = outputRouteMonitor.route.value,
            audioPipeline = audioPipelineState.diagnostics.value,
        ).withPlaybackError(displayedError).let { state ->
            if (displayedError != null && stickyErrorAutoSkipped && activePlaybackError == null &&
                metadata.mediaId != stickyErrorMediaId
            ) {
                state.copy(
                    diagnostics = state.diagnostics.copy(lastCommand = PlaybackErrorSkipCommand),
                )
            } else {
                state
            }
        }
        val position = player.toPlaybackPositionState()
        if (remapQueue) {
            retainQueueLookups(player)
            val mappedQueue = player.toPlaybackQueueState()
            updateState(_playbackQueue, mappedQueue)
            // Share the already mapped rows instead of retaining a second full queue copy.
            persistenceQueueCache.snapshot(player, player.currentTimeline, player.mediaItemCount,
                readQueue = { mappedQueue }, readShuffleOrder = { player.queueShuffleOrder() })
        } else {
            val currentQueue = _playbackQueue.value
            val newIndex = player.currentMediaItemIndex.takeIf { it in 0 until player.mediaItemCount } ?: -1
            if (currentQueue.currentIndex != newIndex) {
                updateState(_playbackQueue, currentQueue.copy(currentIndex = newIndex))
            }
        }
        activeReplayGainTrackGainDb = enginePolicy.activeReplayGainTrackGainDb
        activeReplayGainTrackId = metadata.mediaId
        val status = player.toEchoPlaybackStatus(diagnostics.diagnostics).let { state ->
            if (activePlaybackError == null) {
                state.copy(diagnostics = diagnostics.diagnostics)
            } else {
                state.copy(
                    state = EchoPlaybackState.Error,
                    isPlaying = false,
                    diagnostics = diagnostics.diagnostics,
                )
            }
        }

        updateState(_playbackMetadata, metadata)
        updateState(_playbackControls, controls)
        _storageBusy.value = activePlaybackError == null && player.playWhenReady &&
            (player.playbackState == Player.STATE_BUFFERING || player.playbackState == Player.STATE_READY)
        updateState(_playbackDiagnostics, diagnostics)
        updateState(_playbackPosition, position)
        updateState(_playbackStatus, status.withPlaybackOptions())

        val trackId = metadata.track?.id
        if (trackId != lastTrackId) {
            lastTrackId = trackId
            onTrackChanged(trackId)
        }
        if (trackId != null && trackId != lastActivatedTrackId && controls.isPlaying) {
            lastActivatedTrackId = trackId
            onTrackActivated(trackId)
        }
        persistPlaybackSession(force = player.mediaItemCount <= 0)
    }

    private fun updateUsbDiagnostics(status: EchoUsbAudioStatus) {
        val diagnostics = _playbackDiagnostics.value.diagnostics
            .withUsbAudioStatus(status)
            .withOutputRoute(outputRouteMonitor.route.value)
            .withAudioPipeline(audioPipelineState.diagnostics.value)
            .withSoundEffectRuntime(app.echo.android.playback.EchoSoundEffectRuntime.status.value)
        updateState(_playbackDiagnostics, PlaybackDiagnosticsState(diagnostics, diagnostics.lastError))
        updateState(_playbackStatus, _playbackStatus.value.copy(diagnostics = diagnostics).withPlaybackOptions())
    }

    fun refreshOutputRoute() {
        outputRouteMonitor.refreshBluetoothPermission()
    }

    private fun withController(
        replacesQueue: Boolean = false,
        playWhenReady: Boolean? = if (replacesQueue) true else null,
        changesPlaybackIntent: Boolean = replacesQueue || playWhenReady != null,
        action: MediaController.() -> Unit,
    ) {
        if (cleared) return
        if (changesPlaybackIntent) controllerActionRevision++
        val mediaController = controller
        if (
            mediaController != null && mediaController.isConnected &&
            !shouldQueueControllerActionUntilSessionReady(sessionReadyForCommands)
        ) {
            disconnectionRecoveryAttempts = 0
            mediaController.action()
        } else {
            pendingControllerActions.add(PendingControllerAction(replacesQueue, playWhenReady, action))
            if (mediaController != null && !mediaController.isConnected) {
                handleControllerDisconnected(mediaController, controllerGeneration)
            }
            if (controller == null && controllerConnectionCancel == null && controllerRetryJob?.isActive != true) {
                disconnectionRecoveryAttempts = 0
                connectController()
            }
        }
    }

    private fun flushPendingControllerActions(mediaController: MediaController) {
        while (mediaController.isConnected && controller === mediaController && pendingControllerActions.isNotEmpty()) {
            val pending = pendingControllerActions.removeFirst()
            mediaController.run(pending.action)
        }
    }

    // 进度 tick 只写 _playbackPosition,避免高频重发 _playbackStatus 触发整树重组;
    // status 的 positionMs 仅在播放器事件(updatePlaybackCore)时刷新。
    private fun updatePlaybackPosition(player: Player) {
        updateState(_playbackPosition, player.toPlaybackPositionState())
    }

    private fun startSleepTimerUiUpdates() {
        sleepTimerJob?.cancel()
        if (EchoPlaybackProcessRuntime.sleepTimerMode == EchoSleepTimerMode.Off) return
        sleepTimerJob = EchoPlaybackProcessRuntime.scope.launch {
            while (EchoPlaybackProcessRuntime.sleepTimerMode != EchoSleepTimerMode.Off) {
                val remaining = sleepTimerRemainingMs()
                updatePlaybackStatusOptions()
                // The service owns deadline/track-boundary stopping; this ticker only refreshes UI.

                val delayMs = if (remaining <= EchoSleepTimerPolicy.FadeMs) 250L else SLEEP_TIMER_TICK_MS
                delay(delayMs.milliseconds)
            }
            controller?.let(::updatePlaybackCore) ?: updatePlaybackStatusOptions()
        }
    }

    private fun updatePlaybackStatusOptions() {
        updateState(_playbackStatus, _playbackStatus.value.withPlaybackOptions())
    }

    private fun EchoPlaybackStatus.withPlaybackOptions(): EchoPlaybackStatus =
        copy(
            autoMix = EchoPlaybackProcessRuntime.autoMixStatus.value,
            diagnostics = diagnostics.withAudioPipeline(audioPipelineState.diagnostics.value),
            sleepTimerRemainingMs = sleepTimerRemainingMs(),
            sleepTimerMode = EchoPlaybackProcessRuntime.sleepTimerMode,
            sleepTimerMinutes = EchoPlaybackProcessRuntime.sleepTimerRequestedMinutes,
            sleepTimerFinishingCurrentTrack = EchoPlaybackProcessRuntime.sleepTimerFinishingCurrentTrack,
            replayGainEnabled = this@PlaybackController.replayGainEnabled,
            replayGainMode = EchoPlaybackProcessRuntime.replayGainMode,
            replayGainPreampDb = this@PlaybackController.replayGainPreampDb,
            replayGainTrackGainDb = enginePolicy.activeReplayGainTrackGainDb
                ?: activeReplayGainTrackGainDb,
            replayGainTagsLoaded = enginePolicy.activeReplayGainTagsLoaded,
        )

    private fun sleepTimerRemainingMs(): Long {
        val position = _playbackPosition.value
        return EchoPlaybackProcessRuntime.sleepTimerRemainingMs(
            trackRemainingMs = (position.durationMs - position.positionMs).coerceAtLeast(0L),
            trackDurationKnown = position.durationMs > 0L,
        )
    }

    private fun PlaybackDiagnosticsState.withPlaybackError(error: EchoPlaybackError?): PlaybackDiagnosticsState {
        if (error == null) return this
        val diagnosticsWithError = diagnostics.copy(
            lastCommand = "error",
            lastError = error,
        )
        return copy(
            diagnostics = diagnosticsWithError,
            lastError = error,
        )
    }

    private fun MediaController.recoverAfterSkip() {
        if (
            PlaybackSessionPolicy.shouldPrepareBeforePlay(
                hasPlayerError = playerError != null,
                playbackStateIdle = playbackState == Player.STATE_IDLE,
            )
        ) {
            prepare()
        }
        if (PlaybackSessionPolicy.skipShouldCallPlay()) {
            play()
        }
    }

    private fun MediaController.recoverAndPlay() {
        if (
            PlaybackSessionPolicy.shouldPrepareBeforePlay(
                hasPlayerError = playerError != null,
                playbackStateIdle = playbackState == Player.STATE_IDLE,
            )
        ) {
            prepare()
        }
        play()
    }

    private fun <T> updateState(flow: MutableStateFlow<T>, value: T) {
        if (flow.value != value) {
            flow.value = value
        }
    }

    private suspend fun restorePlaybackSessionIfNeeded(mediaController: MediaController) {
        if (restoredPlaybackSession) {
            restoreCompleted = shouldMarkSavedSessionRestoreComplete(sessionLoadFailed = false)
            return
        }
        restoredPlaybackSession = true
        val session = try {
            withContext(Dispatchers.IO) {
                settingsStore.getSavedPlaybackSession()
            }
        } catch (cancelled: CancellationException) {
            restoredPlaybackSession = false
            throw cancelled
        } catch (error: Exception) {
            EchoErrorLog.record(
                EchoErrorSource.Playback,
                error.message ?: "Saved playback session could not be restored.",
                throwable = error,
            )
            restoredPlaybackSession = false
            return
        }
        if (session == null) {
            restoreCompleted = shouldMarkSavedSessionRestoreComplete(sessionLoadFailed = false)
            return
        }
        if (mediaController.mediaItemCount > 0 || mediaController.currentMediaItem != null) {
            restoreCompleted = shouldMarkSavedSessionRestoreComplete(sessionLoadFailed = false)
            mergeReplayGainLookupsFromPlayer(mediaController)
            return
        }
        if (
            shouldAbandonSavedSessionRestoreForPendingQueueReplace(
                pendingControllerActions.map { it.replacesQueue },
            )
        ) {
            return
        }
        try {
            sampleRatesByMediaId.clear()
            replayGainUrisByMediaId.clear()
            session.queue.forEach { track ->
                replayGainUrisByMediaId[track.id] = track.uri
                track.sampleRateHz?.takeIf { it > 0 }?.let { sampleRatesByMediaId[track.id] = it }
            }
            val restoredQueue = resolveEchoLinkQueue(session.queue, session.currentIndex)
            restoredQueue.forEach { track ->
                track.sampleRateHz?.takeIf { it > 0 }?.let { sampleRatesByMediaId[track.id] = it }
            }
            enginePolicy.mergeSampleRates(restoredQueue.associate { it.id to it.sampleRateHz })
            enginePolicy.mergeReplayGainUris(restoredQueue.associate { it.id to it.uri })
            mediaController.setMediaItems(
                restoredQueue.map { it.toMediaItem() },
                session.currentIndex,
                if (EchoRadioStation.isRadio(restoredQueue[session.currentIndex].id)) androidx.media3.common.C.TIME_UNSET else session.positionMs,
            )
            mediaController.shuffleModeEnabled = session.shuffleEnabled
            mediaController.repeatMode = session.repeatMode.toPlayerRepeatMode()
            mediaController.sendCustomCommand(EchoPlaybackSessionCommands.editQueue, android.os.Bundle().apply {
                putString("action", "restore_order")
                putIntArray("order", session.shuffleOrder.toIntArray())
                session.shuffleResume?.let { putBundle("shuffleResume", it.toShuffleResumeBundle()) }
            })
            mediaController.setPlaybackParameters(
                PlaybackParameters(session.playbackSpeed, session.playbackPitch),
            )
            val queueUris = restoredQueue[session.currentIndex].let { if (EchoRadioStation.isRadio(it.id)) emptyList() else listOf(it.uri) }
            val unresolvedEchoLink = queueHasUnresolvedEchoLinkUris(queueUris)
            val requiresWebDavAuth = queueRequiresWebDavAuth(queueUris)
            val webDavAuthReady = EchoRemotePlaybackAuthRegistry.isWebDavAuthReadyForUris(queueUris)
            val requiresSubsonicAuth = queueRequiresSubsonicAuth(queueUris)
            val subsonicAuthReady = EchoRemotePlaybackAuthRegistry.isSubsonicAuthReadyForUris(queueUris)
            val requiresJellyfinAuth = queueRequiresJellyfinAuth(queueUris)
            val jellyfinAuthReady = EchoRemotePlaybackAuthRegistry.isJellyfinAuthReadyForUris(queueUris)
            if (shouldPrepareRestoredQueue(unresolvedEchoLink)) {
                mediaController.prepare()
            }
            if (
                !unresolvedEchoLink &&
                shouldAllowRestoredPlayWhenReady(
                    playWhenReady = session.playWhenReady,
                    queueRequiresWebDavAuth = requiresWebDavAuth,
                    webDavAuthReady = webDavAuthReady,
                    queueRequiresSubsonicAuth = requiresSubsonicAuth,
                    subsonicAuthReady = subsonicAuthReady,
                    queueRequiresJellyfinAuth = requiresJellyfinAuth,
                    jellyfinAuthReady = jellyfinAuthReady,
                )
            ) {
                mediaController.play()
            } else {
                mediaController.pause()
                pendingRestorePlayUntilWebDavAuth = session.playWhenReady &&
                    (
                        unresolvedEchoLink ||
                            (requiresWebDavAuth && !webDavAuthReady) ||
                            (requiresSubsonicAuth && !subsonicAuthReady) ||
                            (requiresJellyfinAuth && !jellyfinAuthReady)
                        )
                pendingRestoreQueueUris = if (pendingRestorePlayUntilWebDavAuth) queueUris else emptyList()
            }
            restoreCompleted = shouldMarkSavedSessionRestoreComplete(sessionLoadFailed = false)
        } catch (cancelled: CancellationException) {
            restoredPlaybackSession = false
            throw cancelled
        } catch (error: Exception) {
            EchoErrorLog.record(
                EchoErrorSource.Playback,
                error.message ?: "Saved playback session could not be applied.",
                throwable = error,
            )
            restoredPlaybackSession = false
        }
    }

    private fun persistPlaybackSession(
        force: Boolean = false,
        persistBecauseOfSeek: Boolean = false,
    ) {
        val mediaController = controller ?: return
        val queueSnapshot = persistenceQueueCache.snapshot(
            mediaController, mediaController.currentTimeline, mediaController.mediaItemCount,
            readQueue = { mediaController.toPlaybackQueueState() },
            readShuffleOrder = { mediaController.queueShuffleOrder() },
        )
        val currentIndex = mediaController.currentMediaItemIndex
            .takeIf { it in 0 until mediaController.mediaItemCount }
            ?: -1
        val signature = playbackSessionPersistSignature(
            currentIndex = currentIndex,
            playWhenReady = mediaController.playWhenReady,
            // This signature is an in-memory deduplication key, not the saved queue identity.
            mediaIds = listOf(queueSnapshot.revision.toString()),
            shuffleEnabled = mediaController.shuffleModeEnabled,
            repeatMode = mediaController.repeatMode,
            playbackSpeed = mediaController.playbackParameters.speed,
            playbackPitch = mediaController.playbackParameters.pitch,
        )
        val positionMs = if (EchoRadioStation.isRadio(mediaController.currentMediaItem?.mediaId)) 0L else mediaController.currentPosition.coerceAtLeast(0L)
        val positionBucket = positionMs / PERSIST_POSITION_BUCKET_MS
        if (
            PlaybackSessionPolicy.shouldSkipUnchangedSessionPersist(
                force = force,
                signature = signature,
                lastSignature = lastPersistedSessionSignature,
                positionBucket = positionBucket,
                lastPositionBucket = lastPersistedPositionBucket,
                persistBecauseOfSeek = persistBecauseOfSeek,
            ) || PlaybackSessionPolicy.shouldSkipUnchangedSessionPersist(
                force = force,
                signature = signature,
                lastSignature = pendingPersistSessionSignature,
                positionBucket = positionBucket,
                lastPositionBucket = pendingPersistPositionBucket,
                persistBecauseOfSeek = persistBecauseOfSeek,
            )
        ) {
            return
        }
        val queue = queueSnapshot.queue.copy(currentIndex = currentIndex)
        val currentTrack = mediaController.currentMediaItem?.toEchoTrackRef(
            durationMs = mediaController.duration.takeIf { it > 0L } ?: 0L,
        )
        val session = if (queue.items.isEmpty() || currentTrack == null || queue.currentIndex !in queue.items.indices) {
            null
        } else {
            EchoSavedPlaybackSession(
                queue = queue.items,
                currentIndex = queue.currentIndex,
                positionMs = positionMs,
                playWhenReady = mediaController.playWhenReady,
                shuffleEnabled = mediaController.shuffleModeEnabled,
                repeatMode = mediaController.repeatMode.toEchoRepeatMode(),
                playbackSpeed = mediaController.playbackParameters.speed,
                playbackPitch = mediaController.playbackParameters.pitch,
                shuffleOrder = queueSnapshot.shuffleOrder,
                shuffleResume = EchoPlaybackProcessRuntime.shuffleResumeFor(currentTrack.queueContext?.entryId),
            )
        }
        if (
            session == null &&
            !PlaybackSessionPolicy.shouldPersistNullSavedSession(mediaController.mediaItemCount)
        ) {
            return
        }
        if (
            !PlaybackSessionPolicy.shouldPersistSavedSession(
                restoreCompleted = restoreCompleted,
                hasPendingPlay = PlaybackSessionPolicy.hasBlockingPendingPlay(
                    pendingQueueReplace = pendingControllerActions.any { it.replacesQueue },
                    pendingAuthRestorePlay = pendingRestorePlayUntilWebDavAuth,
                ),
                queueEmpty = session == null,
            )
        ) {
            return
        }
        val generation = ++persistenceGeneration
        persistenceJob?.cancel()
        pendingPersistSessionSignature = signature
        pendingPersistPositionBucket = positionBucket
        persistenceJob = EchoPlaybackProcessRuntime.launchIo {
            var saved = false
            try {
                settingsStore.savePlaybackSession(session)
                saved = true
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                // A later playback tick retries because the persisted markers are not advanced.
            } finally {
                withContext(NonCancellable + Dispatchers.Main.immediate) {
                    if (generation == persistenceGeneration) {
                        if (saved) {
                            lastPersistedSessionSignature = signature
                            lastPersistedPositionBucket = positionBucket
                        }
                        pendingPersistSessionSignature = null
                        pendingPersistPositionBucket = null
                    }
                }
            }
        }
    }

    private fun currentQueueUris(): List<String> {
        val mediaController = controller ?: return emptyList()
        return (0 until mediaController.mediaItemCount).mapNotNull { index ->
            mediaController.getMediaItemAt(index).takeUnless { EchoRadioStation.isRadio(it.mediaId) }
                ?.localConfiguration?.uri?.toString()
        }
    }

    private fun retainQueueLookups(player: Player) {
        val ids = HashSet<String>(player.mediaItemCount)
        for (index in 0 until player.mediaItemCount) {
            val id = player.getMediaItemAt(index).mediaId
            if (id.isNotBlank()) ids += id
        }
        if (ids.isEmpty()) return
        sampleRatesByMediaId.keys.retainAll(ids)
        replayGainUrisByMediaId.keys.retainAll(ids)
        enginePolicy.retainQueueLookups(ids)
    }

    private fun mergeReplayGainLookupsFromPlayer(player: Player) {
        val playerUris = LinkedHashMap<String, String>()
        for (index in 0 until player.mediaItemCount) {
            val item = player.getMediaItemAt(index)
            val uri = item.localConfiguration?.uri?.toString().orEmpty()
            if (item.mediaId.isNotBlank() && uri.isNotBlank()) {
                playerUris[item.mediaId] = uri
            }
        }
        val merged = mergePlayerQueueReplayGainUris(replayGainUrisByMediaId, playerUris)
        if (merged != replayGainUrisByMediaId) {
            replayGainUrisByMediaId.clear()
            replayGainUrisByMediaId.putAll(merged)
        }
        enginePolicy.mergeReplayGainUris(merged)
    }

    private fun replaceQueueLookups(tracks: List<EchoTrack>) {
        sampleRatesByMediaId.clear()
        replayGainUrisByMediaId.clear()
        tracks.forEach { track ->
            sampleRatesByMediaId[track.id] = track.sampleRateHz
            replayGainUrisByMediaId[track.id] = track.uri
        }
        enginePolicy.replaceQueueLookups(tracks)
    }

    private suspend fun resolveEchoLinkQueue(
        queue: List<EchoTrackRef>,
        currentIndex: Int,
    ): List<EchoTrackRef> {
        val resolver = echoLinkPlaybackResolver ?: return queue
        return queue.mapIndexed { index, track ->
            if (index != currentIndex || !EchoLinkPlaybackUri.requiresStreamResolve(track.id, track.uri)) {
                track
            } else {
                try { resolver(track) } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { track }
            }
        }
    }

    private fun startDetachedSessionPersistence(mediaController: MediaController) {
        val detachedSettingsStore = settingsStore
        var lastSignature: String? = null
        var lastPositionBucket: Long? = null
        val queueCache = PlaybackPersistenceQueueCache()
        var job: Job? = null
        job = EchoPlaybackProcessRuntime.startProgress(PERSIST_POSITION_BUCKET_MS) { player ->
            if (player !== mediaController) {
                // A new session rebound the runtime; its own persistence tick owns the duty now.
                job?.cancel()
                return@startProgress
            }
            if (!mediaController.isConnected) {
                // The playback service died while the UI was detached; this loop and the
                // controller it holds must not outlive it.
                job?.cancel()
                runCatching { mediaController.release() }
                return@startProgress
            }
            val snapshot = queueCache.snapshot(player, player.currentTimeline, player.mediaItemCount,
                readQueue = { player.toPlaybackQueueState() },
                readShuffleOrder = { player.queueShuffleOrder() })
            val currentIndex = player.currentMediaItemIndex.takeIf { it in 0 until player.mediaItemCount } ?: -1
            val signature = playbackSessionPersistSignature(
                currentIndex = currentIndex,
                playWhenReady = player.playWhenReady,
                mediaIds = listOf(snapshot.revision.toString()),
                shuffleEnabled = player.shuffleModeEnabled,
                repeatMode = player.repeatMode,
                playbackSpeed = player.playbackParameters.speed,
                playbackPitch = player.playbackParameters.pitch,
            )
            val positionBucket = player.currentPosition.coerceAtLeast(0L) / PERSIST_POSITION_BUCKET_MS
            if (signature == lastSignature && positionBucket == lastPositionBucket) return@startProgress
            val queue = snapshot.queue.copy(currentIndex = currentIndex)
            val session = player.toSavedPlaybackSession(queue, snapshot.shuffleOrder)
            // Match the attached path: never overwrite a saved session with null unless the
            // queue itself emptied out.
            if (session == null && !PlaybackSessionPolicy.shouldPersistNullSavedSession(player.mediaItemCount)) {
                return@startProgress
            }
            withContext(Dispatchers.IO) {
                detachedSettingsStore.savePlaybackSession(session)
            }
            lastSignature = signature
            lastPositionBucket = positionBucket
        }
    }

    private fun resetStickyPlaybackError() {
        consecutiveErrorSkips = 0
        stickyPlaybackError = null
        stickyErrorMediaId = null
        stickyErrorAutoSkipped = false
    }

    private fun resolveProgressUpdateIntervalMs(
        effectivePerformanceMode: EchoEffectivePerformanceMode,
        uiVisibility: PlaybackProgressUiVisibility,
    ): Long =
        when (uiVisibility) {
            PlaybackProgressUiVisibility.Background -> {
                if (effectivePerformanceMode.isLightweight) {
                    LIGHTWEIGHT_BACKGROUND_PROGRESS_INTERVAL_MS
                } else {
                    BACKGROUND_PROGRESS_INTERVAL_MS
                }
            }
            PlaybackProgressUiVisibility.NowPlayingExpanded -> {
                when {
                    effectivePerformanceMode.isLightweight -> LIGHTWEIGHT_NOW_PLAYING_PROGRESS_INTERVAL_MS
                    effectivePerformanceMode.isHighPerformance -> HIGH_PERFORMANCE_NOW_PLAYING_PROGRESS_INTERVAL_MS
                    else -> NOW_PLAYING_PROGRESS_INTERVAL_MS
                }
            }
            PlaybackProgressUiVisibility.MiniPlayer -> {
                when {
                    effectivePerformanceMode.isLightweight -> LIGHTWEIGHT_PROGRESS_INTERVAL_MS
                    effectivePerformanceMode.isHighPerformance -> HIGH_PERFORMANCE_PROGRESS_INTERVAL_MS
                    else -> MINI_PLAYER_PROGRESS_INTERVAL_MS
                }
            }
        }

    private companion object {
        const val NOW_PLAYING_PROGRESS_INTERVAL_MS = 500L
        const val HIGH_PERFORMANCE_NOW_PLAYING_PROGRESS_INTERVAL_MS = 250L
        const val LIGHTWEIGHT_NOW_PLAYING_PROGRESS_INTERVAL_MS = 1_000L
        const val HIGH_PERFORMANCE_PROGRESS_INTERVAL_MS = 500L
        const val MINI_PLAYER_PROGRESS_INTERVAL_MS = 1_000L
        const val LIGHTWEIGHT_PROGRESS_INTERVAL_MS = 2_000L
        const val BACKGROUND_PROGRESS_INTERVAL_MS = 5_000L
        const val LIGHTWEIGHT_BACKGROUND_PROGRESS_INTERVAL_MS = 10_000L
        const val PlaybackErrorSkipCommand = "skip_error"
        const val MIN_PLAYBACK_SPEED = 0.5f
        const val MAX_PLAYBACK_SPEED = 2.0f
        const val SLEEP_TIMER_TICK_MS = 1_000L
        const val MAX_SLEEP_TIMER_MINUTES = 180

        const val PERSIST_POSITION_BUCKET_MS = 15_000L
        const val CONTROLLER_CONNECT_MAX_RETRIES = 3
        const val CONTROLLER_CONNECT_RETRY_MS = 400L
        val PlaybackCoreEvents = intArrayOf(
            Player.EVENT_TIMELINE_CHANGED,
            Player.EVENT_MEDIA_ITEM_TRANSITION,
            Player.EVENT_MEDIA_METADATA_CHANGED,
            Player.EVENT_TRACKS_CHANGED,
            Player.EVENT_PLAYBACK_STATE_CHANGED,
            Player.EVENT_IS_PLAYING_CHANGED,
            Player.EVENT_PLAY_WHEN_READY_CHANGED,
            Player.EVENT_REPEAT_MODE_CHANGED,
            Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED,
            Player.EVENT_PLAYBACK_PARAMETERS_CHANGED,
            Player.EVENT_PLAYER_ERROR,
            Player.EVENT_AUDIO_SESSION_ID,
        )
    }
}

private fun Player.toSavedPlaybackSession(queue: PlaybackQueueState, shuffleOrder: List<Int>): EchoSavedPlaybackSession? {
    if (queue.items.isEmpty() || queue.currentIndex !in queue.items.indices || currentMediaItem == null) return null
    return EchoSavedPlaybackSession(
        queue = queue.items,
        currentIndex = queue.currentIndex,
        positionMs = currentPosition.coerceAtLeast(0L),
        playWhenReady = playWhenReady,
        shuffleEnabled = shuffleModeEnabled,
        repeatMode = repeatMode.toEchoRepeatMode(),
        playbackSpeed = playbackParameters.speed,
        playbackPitch = playbackParameters.pitch,
        shuffleOrder = shuffleOrder,
        shuffleResume = EchoPlaybackProcessRuntime.shuffleResumeFor(queue.currentItem?.queueContext?.entryId),
    )
}
