package app.echo.platform

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.connect.EchoLinkCastSourceTrack
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionResult
import androidx.media3.session.SessionToken
import app.echo.android.model.library.EchoTrack
import app.echo.android.model.library.LibrarySource
import app.echo.android.model.playback.EchoUsbDsdMode
import app.echo.android.model.playback.EchoUsbPcmReconstruction
import app.echo.android.model.playback.EchoUsbPcmUpsamplingMode
import app.echo.android.model.playback.EchoUsbPcmVoicing
import app.echo.android.model.playback.EchoLinkPlaybackUri
import app.echo.android.model.library.CueClipRangeUs
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.playback.EchoShuffleMode
import app.echo.android.model.playback.EchoSleepTimerMode
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.model.playback.EchoTrackTransitionOptions
import app.echo.android.model.radio.EchoRadioStation
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoLibraryQueuePage
import app.echo.android.playback.EchoPlaybackRuntimeOptionsStore
import app.echo.android.playback.EchoPlaybackService
import app.echo.android.playback.EchoPlaybackSessionCommands
import app.echo.android.playback.asQueueEntry
import app.echo.android.playback.queueContext
import app.echo.android.playback.hasUpdatedLocalTags
import app.echo.android.playback.radioNowPlaying
import app.echo.android.playback.toEchoTrackRef
import app.echo.android.playback.toMediaItem
import app.echo.android.playback.toPlaybackControlsState
import app.echo.android.playback.awaitingShuffleConfirmation
import app.echo.android.playback.shufflePreviousIndex
import app.echo.android.plugin.PluginSourceStream
import app.echo.android.plugin.PluginSourceTrack
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

@UnstableApi
internal class EchoPlaybackChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    private val library: LocalLibrary,
    private val broadcast: EchoBroadcastLibrary,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val methods = MethodChannel(messenger, "app.echo.platform/playback")
    private val linkStreams = MethodChannel(messenger, "app.echo.platform/link-playback")
    private val events = EventChannel(messenger, "app.echo.platform/playback/state")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val spectrum = EchoDspSpectrumChannel(messenger, scope)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val commands = Mutex()
    private val dspCommands = Mutex()
    private val connection = Mutex()
    private val headphoneCatalog by lazy { MobileHeadphoneCatalog(context) }
    private val dspDecoder by lazy { MobileDspDecoder(headphoneCatalog) }
    private val output by lazy { EchoPlaybackOutput.get(context) }
    private val preferences = context.getSharedPreferences(PlaybackPreferences, Context.MODE_PRIVATE)
    private var controller: MediaController? = null
    private var sink: EventChannel.EventSink? = null
    private var subscription: Job? = null
    private var publishPending = false
    private val publishRunnable = Runnable {
        publishPending = false
        publish()
    }
    private fun schedulePublish() {
        if (publishPending) return
        publishPending = true
        mainHandler.post(publishRunnable)
    }
    private val localQueue = LocalPlaybackQueue()

    // A paused MediaController can acknowledge shuffle before the engine has
    // installed its traversal. No position update follows while paused.
    private var observedEngine: Player? = null
    private val orderListener = object : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) {
            if (player === observedEngine && (events.contains(Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED) ||
                (player.shuffleModeEnabled && events.containsAny(Player.EVENT_TIMELINE_CHANGED,
                    Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_POSITION_DISCONTINUITY)))) {
                schedulePublish()
            }
        }
    }

    private fun observeEngine(engine: Player?) {
        if (observedEngine === engine) return
        observedEngine?.removeListener(orderListener)
        observedEngine = engine
        engine?.addListener(orderListener)
    }
    private var cloudRetryPoint: CloudRetryPoint? = null
    private val folderResume = FolderPlaybackResume(context)
    var onLocalPlayingChanged: ((Boolean) -> Unit)? = null

    fun pauseForRoom() { controller?.takeIf { it.playWhenReady }?.pause() }

    suspend fun lanCastQueue(trackId: String, revision: Long, expectedIndex: Int?): LanCastQueue = commands.withLock {
        val player = player()
        val index = player.currentMediaItemIndex
        if (player.currentMediaItem == null) throw LibraryFailure("nothingToCast", "No track to cast")
        fun isCurrent() = player.isConnected && localQueue.revision == revision &&
            player.currentMediaItemIndex == index && player.currentMediaItem?.mediaId == trackId
        if (!isCurrent() || (expectedIndex != null && expectedIndex != index)) {
            throw LibraryFailure("queueChanged", "The playback queue has changed")
        }
        val audio = player.selectedAudioFormat()
        val end = minOf(player.mediaItemCount, index + EchoLinkCastPolicy.MaxQueueSize)
        val tracks = (index until end).map { occurrence ->
            val item = player.getMediaItemAt(occurrence)
            val track = item.toEchoTrackRef(if (occurrence == index) player.duration else 0L)
            val format = audio.takeIf { occurrence == index }
            EchoLinkCastSourceTrack(
                id = track.id,
                uri = track.uri,
                title = track.title,
                artist = track.artist,
                album = track.album,
                artworkUri = track.artworkUri,
                durationMs = track.durationMs,
                mimeType = item.localConfiguration?.mimeType ?: format?.sampleMimeType,
                sourceId = track.sourceId,
                sampleRateHz = track.sampleRateHz ?: format?.sampleRate?.takeIf { it > 0 },
                channelCount = format?.channelCount?.takeIf { it > 0 },
                clipStartMs = track.clipStartMs,
                clipEndMs = track.clipEndMs,
            )
        }
        LanCastQueue(tracks, player.currentPosition.coerceAtLeast(0), ::isCurrent) {
            if (isCurrent() && player.playWhenReady) player.pause()
        }
    }

    suspend fun playPluginSource(
        pluginId: String,
        tracks: List<PluginSourceTrack>,
        index: Int,
        loadNext: (suspend () -> EchoLibraryQueuePage)?,
        resolve: suspend () -> PluginSourceStream,
    ) = commands.withLock {
        val player = player()
        val stream = resolve()
        val items = tracks.mapIndexed { i, row ->
            val item = row.toQueueItem(pluginId).asQueueEntry()
            if (i == index) item.withPluginStream(pluginId, stream) else item
        }
        val engine = EchoPlaybackProcessRuntime.enginePolicyOrNull()
        engine?.replaceQueueLookups(emptyList())
        if (loadNext != null) requireNotNull(engine).continueLibraryQueue(items, loadNext)
        player.restoreMusicModeIfNeeded()
        player.setMediaItems(items, index, 0)
        player.prepare()
        player.play()
    }

    suspend fun submitPluginQueue(
        pluginId: String,
        tracks: List<PluginSourceTrack>,
        mode: PluginSourceQueueMode,
        canUseSource: () -> Boolean,
    ) = commands.withLock {
        val player = player()
        check(player.isConnected && canUseSource())
        if (mode != PluginSourceQueueMode.Replace && !player.currentMediaItem?.mediaId.isBroadcast()) {
            require(player.mediaItemCount + tracks.size <= 1_000)
        }
        val items = tracks.map { it.toQueueItem(pluginId) }
        when {
            mode == PluginSourceQueueMode.Replace -> {
                player.restoreMusicModeIfNeeded()
                player.setMediaItems(items, 0, 0)
                player.prepare()
                player.play()
            }
            player.mediaItemCount == 0 || player.currentMediaItem?.mediaId.isBroadcast() -> {
                player.restoreMusicModeIfNeeded()
                player.pause()
                player.stop()
                player.setMediaItems(items, 0, 0)
            }
            mode == PluginSourceQueueMode.Next -> player.enqueueNext(items.single())
            else -> player.addMediaItems(items)
        }
    }

    fun activePluginSource(trackId: String): PluginSourceMedia? =
        PluginSourceMedia.from(controller?.currentMediaItem?.takeIf { it.mediaId == trackId })

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) { onLocalPlayingChanged?.invoke(isPlaying) }

        override fun onTimelineChanged(timeline: androidx.media3.common.Timeline, reason: Int) {
            if (reason == Player.TIMELINE_CHANGE_REASON_PLAYLIST_CHANGED) localQueue.changed()
        }
        override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) {
            if (oldPosition.mediaItem !== newPosition.mediaItem) {
                folderResume.record(oldPosition.mediaItem, oldPosition.positionMs, force = true)
            }
            folderResume.record(newPosition.mediaItem, newPosition.positionMs, force = true)
        }
        override fun onEvents(player: Player, events: Player.Events) {
            if (events.contains(Player.EVENT_PLAYBACK_PARAMETERS_CHANGED)) output.enforceDirectSpeed(player)
            if (events.contains(Player.EVENT_IS_PLAYING_CHANGED)) {
                folderResume.record(player.currentMediaItem, player.currentPosition, force = true)
            }
            schedulePublish()
        }
    }

    init {
        library.collections.startHistory()
        library.smartRadio.start()
        EchoPlaybackProcessRuntime.setStreamResolver { mediaId, uri ->
            val source = EchoLinkPlaybackUri.sourceKey(mediaId, uri) ?: return@setStreamResolver null
            val id = EchoLinkPlaybackUri.trackId(mediaId, uri) ?: return@setStreamResolver null
            withContext(Dispatchers.Main.immediate) { resolveLinkStream(source, id) }
        }
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        onCancel(null)
        this.sink = sink
        subscription = scope.launch {
            connectAndPublish()
            val surfaceChanges = EchoPlaybackProcessRuntime.surface
                .map { it.copy(positionMs = 0L, listen = null, finishedListen = null) }
                .distinctUntilChanged()
            val transitions = EchoPlaybackProcessRuntime.autoMixStatus
                .map { it.stage to it.reason }.distinctUntilChanged()
            combine(
                surfaceChanges, output.changes, transitions,
                EchoPlaybackProcessRuntime.audioPipelineState.diagnostics.map { it.decoder.name }.distinctUntilChanged(),
                combine(EchoSleepTimer.changes, EchoPlaybackProcessRuntime.abLoop, library.smartRadio.changes,
                    EchoPlaybackProcessRuntime.queuePaging) { _, _, _, _ -> Unit },
            ) { _, _, _, _, _ -> Unit }.collect { schedulePublish() }
        }
    }

    override fun onCancel(arguments: Any?) {
        subscription?.cancel()
        subscription = null
        mainHandler.removeCallbacks(publishRunnable)
        publishPending = false
        sink = null
        observeEngine(null)
    }

    fun close() {
        onCancel(null)
        spectrum.close()
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        scope.cancel()
        EchoPlaybackProcessRuntime.setStreamResolver(null)
        val player = controller
        controller = null
        player?.removeListener(listener)
        player?.release()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "folderResume") {
            scope.launch {
                try {
                    val folder = requireNotNull(call.argument<String>("folderId"))
                    val point = folderResume.read(folder)
                    val rank = point?.let { library.collections.folderPosition(folder, it.id) }
                    result.success(if (point != null && rank != null) mapOf(
                        "trackId" to point.id, "index" to rank.first,
                        "positionMs" to if (rank.second > 0 && point.positionMs >= rank.second) 0 else point.positionMs,
                    ) else null)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    result.error("playbackUnavailable", "Could not read folder playback", null)
                }
            }
            return
        }
        if (call.method == "searchHeadphoneCatalog") {
            scope.launch {
                try {
                    result.success(headphoneCatalog.search(call))
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    result.error("headphoneCatalogUnavailable", "Could not load the headphone catalog", null)
                }
            }
            return
        }
        if (call.method == "smartRadioRules") {
            result.success(library.smartRadio.rulesWire())
            return
        }
        if (call.method == "usbDiagnostics") {
            result.success(output.usbDiagnostics())
            return
        }
        if (call.method !in setOf("setListeningPolicy", "setUsbOptions", "play", "playMoment", "enqueue", "enqueueAlbum", "playlistQueue", "queueSnapshot", "editQueue", "setAbLoop", "saveNavidromeQueue", "playLinkTrack", "playLinkQueue", "playLinkHandoff", "linkHandoffWindow", "pauseHandoff", "playCloud", "playQueued", "playRadio", "playEpisode", "toggle", "retryCloudPlayback", "seek", "previous", "next", "setPlaybackSpeed", "setExclusive", "setUsbAutoRequest", "setAudioRoutePolicy", "setDsdMode", "setPcmUpsampling", "setPlaybackDsp", "setMixWithOtherApps", "setTrackTransitions", "setShuffleRule", "requestUsbAccess", "setPlayMode", "setSleepTimer", "setSmartRadioRules", "smartRadioFeedback")) {
            result.notImplemented()
            return
        }
        scope.launch {
            try {
                if (call.method == "playMoment" && call.argument<String>("id")?.startsWith(CLIP_PREFIX) == true) {
                    playSavedRange(requireNotNull(call.argument("query")), requireNotNull(call.argument("id")))
                    publish()
                    result.success(null)
                    return@launch
                }
                if (call.method == "linkHandoffWindow") {
                    result.success(commands.withLock {
                        val player = player()
                        val index = requireNotNull(call.argument<Int>("index"))
                        val source = requireNotNull(call.argument<String>("source"))
                        checkHandoff(player, call, index)
                        fun trackAt(offset: Int): String? {
                            val id = player.getMediaItemAt(offset).mediaId
                            if (EchoLinkPlaybackUri.sourceKey(id, "") != source) return null
                            return EchoLinkPlaybackUri.trackIdFromMediaId(id)
                        }
                        // Keep the selected occurrence, its successors, then as much history
                        // as fits the Core's queueReplace limit. Do not cross source boundaries.
                        val ids = ArrayDeque<String>()
                        var end = index
                        while (end < player.mediaItemCount && ids.size < 1024) {
                            ids.addLast(trackAt(end) ?: break)
                            end++
                        }
                        var start = index
                        while (start > 0 && ids.size < 1024) {
                            ids.addFirst(trackAt(start - 1) ?: break)
                            start--
                        }
                        mapOf(
                            "trackIds" to ids.toList(), "startIndex" to index - start,
                            "sourceQueueId" to player.getMediaItemAt(index).mediaMetadata.extras?.getString("echoLinkQueueId"),
                            "partial" to (start > 0 || end < player.mediaItemCount),
                        )
                    })
                    return@launch
                }
                if (call.method == "queueSnapshot") {
                    val player = commands.withLock { player() }
                    val page = if (call.argument<Boolean>("window") == true) {
                        localQueue.window(
                            player, requireNotNull(call.argument<Int>("offset")),
                            requireNotNull(call.argument<Int>("limit")),
                            call.argument<Number>("expectedRevision")?.toLong(),
                            call.argument<Boolean>("includeNextUp") == true,
                        )
                    } else {
                        localQueue.snapshot(
                            player, EchoPlaybackProcessRuntime.enginePolicyOrNull()?.boundPlayer(),
                            call.argument<Number>("knownRevision")?.toLong(),
                            offset = call.argument<Int>("offset") ?: 0,
                            limit = call.argument<Int>("limit"),
                            expectedRevision = call.argument<Number>("expectedRevision")?.toLong(),
                        )
                    }
                    result.success(page)
                    return@launch
                }
                if (call.method == "saveNavidromeQueue") {
                    val source = requireNotNull(call.argument<String>("sourceId"))
                    val snapshot = commands.withLock {
                        val player = player()
                        val index = player.currentMediaItemIndex
                        if (index !in 0 until player.mediaItemCount) throw LibraryFailure("navidromeQueueMismatch", "No server queue")
                        val ids = (0 until player.mediaItemCount).map { i ->
                            NavidromeMedia.from(player.getMediaItemAt(i).toEchoTrackRef().uri)
                                ?.takeIf { it.source == source }?.key
                                ?: throw LibraryFailure("navidromeQueueMismatch", "Queue contains another source")
                        }
                        Triple(ids, index, player.currentPosition)
                    }
                    kotlinx.coroutines.withContext(Dispatchers.IO) {
                        val expected = requireNotNull(call.argument<String>("revision"))
                        MobileCloudLibrary.get(context).navidrome(source).saveQueue(
                            source, snapshot.first, snapshot.second, snapshot.third, expected,
                        )
                    }
                    result.success(null)
                    return@launch
                }
                // AutoEq loads its catalog off the main thread. Transport stays available.
                if (call.method == "setPlaybackDsp") {
                    dspCommands.withLock {
                        val bitPerfect = requireNotNull(call.argument<Boolean>("bitPerfect"))
                        val dsp = dspDecoder.decode(call)
                        commands.withLock {
                            val wasLocked = output.speedLocked
                            output.setPlaybackDsp(dsp, bitPerfect)
                            if (wasLocked != output.speedLocked) {
                                output.enforceDirectSpeed(controller)
                                publish()
                            }
                        }
                    }
                    result.success(null)
                    return@launch
                }
                commands.withLock {
                    when (call.method) {
                        "setExclusive" -> {
                            output.setExclusive(requireNotNull(call.argument<Boolean>("enabled")), controller)
                        }
                        "setDsdMode" -> {
                            val mode = EchoUsbDsdMode.entries.firstOrNull { it.id == call.argument<String>("mode") }
                            output.setDsdMode(requireNotNull(mode))
                        }
                        "setPcmUpsampling" -> {
                            val mode = EchoUsbPcmUpsamplingMode.entries.firstOrNull { it.id == call.argument<String>("mode") }
                            val voicing = call.argument<String>("voicing")?.let { id ->
                                requireNotNull(EchoUsbPcmVoicing.entries.firstOrNull { it.id == id })
                            }
                            val reconstruction = call.argument<String>("reconstruction")?.let { id ->
                                requireNotNull(EchoUsbPcmReconstruction.entries.firstOrNull { it.id == id })
                            }
                            output.setPcmUpsampling(requireNotNull(mode), voicing, reconstruction)
                        }
                        "setListeningPolicy" -> output.setListeningPolicy(call)
                        "setUsbOptions" -> output.setUsbOptions(call)
                        "setMixWithOtherApps" -> output.setMixWithOtherApps(requireNotNull(call.argument<Boolean>("enabled")))
                        "setUsbAutoRequest" -> output.setUsbAutoRequest(requireNotNull(call.argument<Boolean>("enabled")))
                        "setAudioRoutePolicy" -> output.setAudioRoutePolicy(
                            pauseOnDisconnect = requireNotNull(call.argument<Boolean>("pauseOnDisconnect")),
                            resumeOnReconnect = requireNotNull(call.argument<Boolean>("resumeOnReconnect")),
                        )
                        "setShuffleRule" -> setShuffleRule(call)
                        "setTrackTransitions" -> EchoPlaybackRuntimeOptionsStore.setTrackTransitions(
                            EchoTrackTransitionOptions(
                                smartEnabled = requireNotNull(call.argument<Boolean>("smartEnabled")),
                                keepOutro = call.argument<Boolean>("keepOutro") == true,
                                fadeEnabled = requireNotNull(call.argument<Boolean>("fadeEnabled")),
                                fadeDurationMs = requireNotNull(call.argument<Int>("fadeDurationMs")),
                                playPauseFadeEnabled = requireNotNull(call.argument<Boolean>("playPauseFadeEnabled")),
                            ),
                        )
                        "requestUsbAccess" -> output.requestUsbAccess()
                        else -> runTransport(player(), call)
                    }
                }
                // Settings publish changes through the player and output listeners.
                if (call.method !in setOf("setListeningPolicy", "setMixWithOtherApps", "setUsbAutoRequest", "setAudioRoutePolicy", "setTrackTransitions", "setShuffleRule", "setPlaybackSpeed")) publish()
                result.success(null)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: LibraryFailure) {
                result.error(error.code, error.message, null)
            } catch (error: CloudFailure) {
                result.error(error.code, "Cloud playback operation failed", null)
            } catch (_: IllegalArgumentException) {
                result.error("invalidPlaybackRequest", "Invalid playback request", null)
            } catch (_: Exception) {
                result.error("playbackUnavailable", "Could not complete the playback request", null)
            }
        }
    }

    suspend fun removeHiddenTracks(ids: Set<String>) = commands.withLock {
        val player = controller?.takeIf { it.isConnected } ?: return@withLock
        player.sendCustomCommand(EchoPlaybackSessionCommands.editQueue, Bundle().apply {
            putString("action", EchoPlaybackSessionCommands.EDIT_REMOVE_HIDDEN_TRACKS)
            putStringArrayList("trackIds", ArrayList(ids))
        })
        Unit
    }

    suspend fun activeResource(trackId: String): EchoTrackRef? = commands.withLock {
        player().currentMediaItem?.takeIf { it.mediaId == trackId }?.toEchoTrackRef()
    }

    suspend fun openedAudio(trackId: String): EchoTrackRef? = commands.withLock {
        if (!trackId.startsWith(INCOMING_AUDIO_ID_PREFIX)) return@withLock null
        player().currentMediaItem?.takeIf { it.mediaId == trackId }?.toEchoTrackRef()
    }

    suspend fun playOpenedFiles(tracks: List<EchoTrack>, collection: Boolean = false) = commands.withLock {
        output // Restore the output preference before opening the session.
        val player = player()
        val items = tracks.map { track ->
            val item = track.toMediaItem().buildUpon().setMimeType(track.mimeType).build()
            if (collection) item.asQueueEntry() else item
        }
        if (collection) {
            EchoPlaybackProcessRuntime.enginePolicyOrNull()?.replaceQueueLookups(tracks)
            player.restoreMusicModeIfNeeded()
        }
        player.setMediaItems(items, 0, 0)
        player.prepare()
        player.play()
        publish()
    }

    private fun setShuffleRule(call: MethodCall) {
        val mode = when (call.argument<String>("rule")) {
            "complete" -> EchoShuffleMode.LibraryWide
            "allowRepeats" -> EchoShuffleMode.QueueRandom
            "avoidRecent" -> EchoShuffleMode.AvoidRecent
            "avoidRecent100" -> EchoShuffleMode.AvoidRecentLong
            else -> throw IllegalArgumentException("Unknown shuffle rule")
        }
        val recentCount = requireNotNull(call.argument<Int>("recentCount"))
        require(recentCount in setOf(0, 25, 100))
        if (preferences.getString(ShuffleModeKey, null) != mode.id ||
            preferences.getInt(ShuffleRecentCountKey, 25) != recentCount) {
            preferences.edit().putString(ShuffleModeKey, mode.id).putInt(ShuffleRecentCountKey, recentCount).apply()
        }
        applyShuffleRule(mode, recentCount)
    }

    private suspend fun enqueueAlbum(player: MediaController, albumId: String, next: Boolean) {
        val total = library.albums.trackStats(albumId).first
        val idle = player.mediaItemCount == 0 || player.currentMediaItem?.mediaId.isBroadcast()
        if (idle && total > 0) player.restoreMusicModeIfNeeded()
        enqueueAlbumPages(player, total, idle, next, { player.isConnected }) { offset, count ->
            val ids = library.albums.trackWindow(albumId, offset, count).map { it.id }
            library.queueTracks(ids).map { it.toMediaItem() }
        }
    }

    private suspend fun playlistQueue(player: MediaController, call: MethodCall) {
        val action = requireNotNull(call.argument<String>("action"))
        require(action in setOf("play", "shuffle", "append"))
        val source = buildMap<String, Any?> {
            put("parentKind", "playlist")
            put("parentId", requireNotNull(call.argument<String>("id")))
            put("query", call.argument<String>("query").orEmpty())
            call.argument<Map<String, Any?>>("browse")?.let { put("collectionBrowse", it) }
            if (action == "shuffle") put("shuffleSeed", kotlin.random.Random.nextInt())
        }
        val plan = PlaylistQueue.open(library, source)
        if (action == "append") {
            val idle = player.mediaItemCount == 0 || player.currentMediaItem?.mediaId.isBroadcast()
            if (idle) player.restoreMusicModeIfNeeded()
            enqueueAlbumPages(player, plan.size, idle, false, { player.isConnected }) { offset, count ->
                plan.tracks(offset, count).mapIndexed { i, track ->
                    track.toMediaItem().asQueueEntry(source = plan.origin, sourceTrackId = plan.member(offset + i))
                }
            }
            return
        }
        val page = plan.page(0)
        val items = page.tracks.mapIndexed { i, track ->
            track.toMediaItem().asQueueEntry(source = plan.origin, sourceTrackId = plan.member(i))
        }
        check(player.isConnected)
        folderResume.record(player.currentMediaItem, player.currentPosition, force = true)
        val engine = EchoPlaybackProcessRuntime.enginePolicyOrNull()
        engine?.replaceQueueLookups(page.tracks)
        page.loadNext?.let { requireNotNull(engine).continueLibraryQueue(items, page.nextCursor, it) }
        player.restoreMusicModeIfNeeded()
        library.smartRadio.newQueue()
        player.setMediaItems(items, 0, 0)
        player.prepare()
        player.play()
    }

    private suspend fun MediaController.enqueueNext(item: MediaItem) {
        val command = sendCustomCommand(EchoPlaybackSessionCommands.addNextUp, Bundle().apply {
            putBundle("item", item.toBundleIncludeLocalConfiguration())
            putBoolean("first", true)
        })
        check(awaitCommand(command).resultCode == SessionResult.RESULT_SUCCESS)
    }

    private suspend fun awaitCommand(
        command: com.google.common.util.concurrent.ListenableFuture<SessionResult>,
    ): SessionResult = suspendCancellableCoroutine { continuation ->
        command.addListener({
            if (continuation.isActive) continuation.resumeWith(runCatching { command.get() })
        }, { task -> mainHandler.post(task) })
        continuation.invokeOnCancellation { command.cancel(false) }
    }

    private suspend fun playSavedRange(query: String, id: String) {
        val (player, entryId, moment) = commands.withLock {
            val moment = library.tools.moments.resolve(query, id)
            val track = moment.track
            require(moment.endMs != null && track.uri.isNotBlank())
            val player = player()
            val current = player.currentMediaItem
            if (current?.mediaId == track.id && player.playbackState == Player.STATE_READY) {
                setAbLoop(player, track.id, moment.startMs, moment.endMs, play = true)
                return
            }
            val item = track.toMediaItem().asQueueEntry()
            EchoPlaybackProcessRuntime.enginePolicyOrNull()?.apply {
                cancelLibraryQueueContinuation()
                replaceQueueLookups(listOf(track))
            }
            player.restoreMusicModeIfNeeded()
            player.pause()
            player.setMediaItem(item, moment.startMs)
            player.prepare()
            Triple(player, requireNotNull(item.queueContext()).entryId, moment)
        }
        // The service requires the decoded duration. Waiting must not block transport commands.
        player.awaitClipReady(entryId)
        commands.withLock {
            if (!player.isConnected || player.currentMediaItem?.queueContext()?.entryId != entryId ||
                player.playWhenReady || player.playbackState != Player.STATE_READY) return
            setAbLoop(player, moment.track.id, moment.startMs, requireNotNull(moment.endMs), play = true)
        }
    }

    private suspend fun setAbLoop(player: MediaController, trackId: String,
        start: Long, end: Long, play: Boolean, clear: Boolean = false) {
        require(player.currentMediaItem?.mediaId == trackId)
        val command = player.sendCustomCommand(EchoPlaybackSessionCommands.setAbLoop, Bundle().apply {
            if (!clear) putString("trackId", trackId)
            putLong("startMs", start)
            putLong("endMs", end)
            putBoolean(EchoPlaybackSessionCommands.AB_LOOP_PLAY_NOW, play)
        })
        val result = awaitCommand(command)
        if (result.resultCode != SessionResult.RESULT_SUCCESS) {
            throw LibraryFailure("abLoopInvalid", "The track or loop range is unavailable")
        }
    }

    private suspend fun runTransport(player: MediaController, call: MethodCall) {
        when (call.method) {
            "editQueue" -> localQueue.edit(player, call, removeEntry = { entry, expectedCurrent ->
                val command = player.sendCustomCommand(EchoPlaybackSessionCommands.editQueue, Bundle().apply {
                    putString("action", "remove")
                    putString("entry", entry)
                    putString("expectedCurrent", expectedCurrent)
                })
                if (awaitCommand(command).resultCode != SessionResult.RESULT_SUCCESS) {
                    throw LibraryFailure("queueChanged", "The playback queue has changed")
                }
            }) {
                library.smartRadio.clearUpcoming()
                EchoPlaybackProcessRuntime.enginePolicyOrNull()?.cancelLibraryQueueContinuation()
            }
            "setSmartRadioRules" -> {
                @Suppress("UNCHECKED_CAST")
                library.smartRadio.updateRules(call.arguments as Map<String, Any?>)
            }
            "smartRadioFeedback" -> {
                if (call.argument<Number>("revision")?.toLong() != localQueue.revision) {
                    throw LibraryFailure("queueChanged", "The playback queue has changed")
                }
                library.smartRadio.feedback(
                    requireNotNull(call.argument<Int>("index")), requireNotNull(call.argument<String>("entryId")),
                    call.argument<Boolean>("keep") == true,
                )
            }
            "setAbLoop" -> setAbLoop(player, requireNotNull(call.argument("trackId")),
                call.argument<Number>("startMs")?.toLong() ?: 0L, call.argument<Number>("endMs")?.toLong() ?: 0L,
                call.argument<Boolean>("play") == true, call.argument<Boolean>("clear") == true)
            "setSleepTimer" -> {
                if (!EchoSleepTimer.set(requireNotNull(call.argument<Int>("minutes")), player)) {
                    throw LibraryFailure("sleepTimerNoTrackEnd", "No track with an end is loaded")
                }
            }
            "play" -> {
                val id = requireNotNull(call.argument<String>("trackId"))
                val ids = requireNotNull(call.argument<List<String>>("trackIds"))
                val selected = call.argument<Int>("startIndex") ?: ids.indexOf(id)
                require(ids.size in 1..1000 && selected in ids.indices && ids[selected] == id)
                val resolved = library.queueTrackMap(ids)
                val queue = ids.mapNotNull { sourceId -> resolved[sourceId]?.let { sourceId to it } }
                val index = ids.take(selected).count(resolved::containsKey)
                if (id !in resolved) throw LibraryFailure("trackMissing", "Track is no longer in the local library")
                if (!player.isConnected) throw IllegalStateException("Media session disconnected")
                val position = requireNotNull(call.argument<Number>("positionMs")).toLong().coerceAtLeast(0)
                folderResume.record(player.currentMediaItem, player.currentPosition, force = true)
                val continuation = call.argument<Map<String, Any?>>("continuation")
                val folder = continuation?.takeIf { it["parentKind"] == "folder" && it["shufflePages"] != true }?.get("parentId") as? String
                val members = (continuation?.get("playlistMembers") as? List<*>)?.takeIf { it.size == ids.size }
                val source = folder?.let { FolderPlaybackResume.source(it) }
                    ?: (continuation?.get("parentId") as? String)?.takeIf { members != null }?.let { PlaylistSource + it }
                    ?: SmartRadioAlbum.takeIf { continuation?.get("parentKind") == "album" }
                val items = ids.mapIndexedNotNull { i, sourceId ->
                    resolved[sourceId]?.toMediaItem()?.asQueueEntry(source = source,
                        sourceTrackId = members?.get(i)?.toString() ?: sourceId.takeIf { folder != null })
                }
                val engine = EchoPlaybackProcessRuntime.enginePolicyOrNull()
                engine?.replaceQueueLookups(queue.map { it.second })
                continuation?.takeIf { it["cursor"] is Int }?.let { source ->
                    val pages = LibraryQueuePages(library, source - "playlistMembers", ids.last())
                    requireNotNull(engine).continueLibraryQueue(items, pages.checkpoint(), pages::load)
                }
                player.restoreMusicModeIfNeeded()
                library.smartRadio.newQueue()
                player.setMediaItems(items, index, position)
                player.prepare()
                player.play()
            }
            "playMoment" -> {
                val moment = library.tools.moments.resolve(requireNotNull(call.argument("query")), requireNotNull(call.argument("id")))
                val track = library.queueTracks(listOf(moment.track.id)).firstOrNull() ?: moment.track
                if (track.uri.isBlank()) throw LibraryFailure("trackMissing", "Bookmark source unavailable")
                val engine = EchoPlaybackProcessRuntime.enginePolicyOrNull()
                engine?.replaceQueueLookups(listOf(track))
                player.restoreMusicModeIfNeeded()
                player.setMediaItem(track.toMediaItem().asQueueEntry(), moment.startMs)
                player.prepare()
                player.play()
            }
            "playlistQueue" -> playlistQueue(player, call)
            "enqueueAlbum" -> enqueueAlbum(player, requireNotNull(call.argument("albumId")),
                call.argument<Boolean>("next") == true)
            "enqueue" -> {
                val id = requireNotNull(call.argument<String>("trackId"))
                val next = requireNotNull(call.argument<Boolean>("next"))
                val track = library.queueTracks(listOf(id)).firstOrNull()
                    ?: throw LibraryFailure("trackMissing", "Track is no longer in the local library")
                if (!player.isConnected) throw IllegalStateException("Media session disconnected")
                val item = track.toMediaItem()
                when {
                    player.mediaItemCount == 0 || player.currentMediaItem?.mediaId.isBroadcast() -> {
                        player.restoreMusicModeIfNeeded()
                        player.setMediaItems(listOf(item), 0, 0)
                        player.prepare()
                    }
                    next -> player.enqueueNext(item)
                    else -> player.addMediaItem(item)
                }
            }
            "pauseHandoff" -> {
                checkHandoff(player, call, requireNotNull(call.argument<Int>("index")))
                if (player.currentMediaItem?.mediaId != call.argument<String>("id")) {
                    throw LibraryFailure("queueChanged", "The playback queue has changed")
                }
                player.pause()
            }
            "playLinkTrack", "playLinkQueue", "playLinkHandoff" -> {
                val handoff = call.method == "playLinkHandoff"
                val queue = call.method != "playLinkTrack"
                val tracks = if (queue) requireNotNull(call.argument<List<Map<String, Any?>>>("tracks"))
                    else listOf(requireNotNull(call.arguments<Map<String, Any?>>()))
                require(tracks.size in 1..16)
                val position = call.argument<Number>("positionMs")?.toLong()?.coerceAtLeast(0) ?: 0L
                player.restoreMusicModeIfNeeded()
                if (handoff) player.pause()
                val items = tracks.mapIndexed { index, track ->
                    linkItem(track, useStableUri = index > 0).asQueueEntry()
                }
                val engine = EchoPlaybackProcessRuntime.enginePolicyOrNull()
                engine?.replaceQueueLookups(emptyList())
                if (queue) {
                    call.argument<Map<String, Any?>>("continuation")?.let { cursor ->
                        require(cursor["sourceKey"] == tracks.first()["sourceKey"])
                        requireNotNull(engine).continueLibraryQueue(items) { loadLinkPage(cursor) }
                    }
                }
                player.setMediaItems(items, 0, position)
                if (handoff) {
                    val mode = requireNotNull(call.argument<String>("order"))
                    player.repeatMode = when (mode) {
                        "repeat-one", "shuffle-repeat-one" -> Player.REPEAT_MODE_ONE
                        "repeat-all", "shuffle-repeat-all" -> Player.REPEAT_MODE_ALL
                        else -> Player.REPEAT_MODE_OFF
                    }
                    player.shuffleModeEnabled = mode.startsWith("shuffle")
                    player.rememberMusicMode()
                    val rate = (call.argument<Number>("rate")?.toFloat() ?: 1f).coerceIn(.5f, 2f)
                    player.playbackParameters = if (output.speedLocked) PlaybackParameters.DEFAULT else PlaybackParameters(rate)
                }
                player.prepare()
                if (!handoff || call.argument<Boolean>("playing") == true) player.play()
            }
            "playCloud" -> {
                val id = requireNotNull(call.argument<String>("sourceId"))
                val rows = requireNotNull(call.argument<List<Map<String, Any?>>>("tracks"))
                val index = requireNotNull(call.argument<Int>("index"))
                val from = requireNotNull(call.argument<Number>("positionMs")).toLong().coerceAtLeast(0)
                val limit = if (id.startsWith(MobileNavidrome.prefix)) MobileNavidrome.playbackQueueLimit else 200
                require(id.length in 1..512 && rows.size in 1..limit && index in rows.indices)
                val items = rows.map { cloudQueueItem(id, it).asQueueEntry() }
                val engine = EchoPlaybackProcessRuntime.enginePolicyOrNull()
                engine?.replaceQueueLookups(emptyList())
                call.argument<Map<String, Any?>>("continuation")?.let { source ->
                    val pages = CloudQueuePages(MobileCloudLibrary.get(context), id, source)
                    requireNotNull(engine).continueLibraryQueue(items, pages::load)
                }
                player.restoreMusicModeIfNeeded()
                player.setMediaItems(items, index, from)
                player.prepare()
                player.play()
            }
            "playQueued" -> {
                val id = requireNotNull(call.argument<String>("trackId"))
                val occurrence = call.argument<Int>("occurrence")
                val index = if (occurrence == null && player.currentMediaItem?.mediaId == id) player.currentMediaItemIndex
                else (0 until player.mediaItemCount).asSequence().filter { player.getMediaItemAt(it).mediaId == id }
                    .elementAtOrNull(occurrence ?: 0)
                    ?: throw LibraryFailure("trackMissing", "The song is no longer in the queue")
                val from = requireNotNull(call.argument<Number>("positionMs")).toLong().coerceAtLeast(0)
                player.seekTo(index, from)
                if (player.playbackState == Player.STATE_IDLE || player.playerError != null) player.prepare()
                player.play()
            }
            "playRadio" -> {
                val station = call.radioStation()
                // The lock screen shows the genre rather than the stream host when there is one.
                val track = station.toTrack().let { if (station.genre.isBlank()) it else it.copy(artist = station.genre) }
                val base = track.toEchoTrackRef().toMediaItem()
                val artwork = call.argument<ByteArray>("artworkBytes")?.takeIf { it.size in 1..RadioArtworkMaxBytes }
                val item = base.buildUpon()
                    .setMimeType(track.mimeType ?: MimeTypes.AUDIO_AAC.takeIf {
                        Uri.parse(track.uri).path?.endsWith(".aac", ignoreCase = true) == true
                    })
                    .apply {
                        if (artwork != null) setMediaMetadata(
                            base.mediaMetadata.buildUpon()
                                .setArtworkData(artwork, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
                                .build(),
                        )
                    }
                    .build()
                player.playBroadcast(item, C.TIME_UNSET)
            }
            "playEpisode" -> {
                val episode = requireNotNull(broadcast.podcasts.store.episode(call.text("id")))
                val track = episode.toTrack(broadcast.feed(episode.feedId))
                val from = if (episode.played || call.argument<Boolean>("restart") == true) 0 else episode.positionMs
                val item = track.toEchoTrackRef().toMediaItem()
                val mime = if (item.localConfiguration?.uri?.lastPathSegment?.endsWith(".m3u8", ignoreCase = true) == true) {
                    MimeTypes.APPLICATION_M3U8
                } else track.mimeType
                player.playBroadcast(item.buildUpon().setMimeType(mime).build(), from)
            }
            "retryCloudPlayback" -> {
                val expected = CloudRetryKey(requireNotNull(call.argument("trackId")),
                    requireNotNull(call.argument("index")), requireNotNull(call.argument<Number>("revision")).toLong())
                if (cloudKey(player) != expected || player.playerError == null)
                    throw LibraryFailure("queueChanged", "The failed queue item changed")
                retryCloudPlayback(player, expected)
            }
            "toggle" -> if (player.currentMediaItem != null) {
                val cloud = cloudKey(player)
                val alreadyRequested = player.playWhenReady && player.playerError == null &&
                    (player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING)
                val play = call.argument<Boolean>("play") ?: !alreadyRequested
                if (!play) {
                    player.pause()
                } else if (cloud != null && player.playerError != null) {
                    retryCloudPlayback(player, cloud)
                } else {
                    if (player.playbackState == Player.STATE_ENDED) player.seekToDefaultPosition()
                    if (player.playbackState == Player.STATE_IDLE || player.playerError != null) player.prepare()
                    player.play()
                }
            }
            "seek" -> if (!EchoRadioStation.isRadio(player.currentMediaItem?.mediaId)) {
                player.seekTo(requireNotNull(call.argument<Number>("positionMs")).toLong().coerceAtLeast(0))
            }
            "setPlaybackSpeed" -> {
                val speed = requireNotNull(call.argument<Number>("speed")).toFloat()
                require(speed in 0.5f..2f)
                val nightcore = requireNotNull(call.argument<Boolean>("nightcore"))
                if (output.speedLocked) return
                check(player.isCommandAvailable(Player.COMMAND_SET_SPEED_AND_PITCH))
                val next = PlaybackParameters(speed, if (nightcore) speed else 1f)
                val modeChanged = preferences.getBoolean("nightcore", false) != nightcore
                if (modeChanged) preferences.edit().putBoolean("nightcore", nightcore).apply()
                if (player.playbackParameters != next) {
                    player.playbackParameters = next
                } else if (modeChanged && speed == 1f) {
                    // Media3 emits no parameter event when only the mode at 1x changes.
                    publish()
                }
            }
            "previous" -> player.seekToPrevious()
            "next" -> if (EchoPlaybackProcessRuntime.enginePolicyOrNull()?.advanceLibraryQueueAtTail() != true &&
                !library.smartRadio.advanceAtTail()) player.seekToNextMediaItem()
            "setPlayMode" -> {
                if (player.currentMediaItem?.mediaId.isBroadcast()) return
                player.repeatMode = when (requireNotNull(call.argument<String>("repeat"))) {
                    "off" -> Player.REPEAT_MODE_OFF
                    "one" -> Player.REPEAT_MODE_ONE
                    "all" -> Player.REPEAT_MODE_ALL
                    else -> throw IllegalArgumentException("Unknown repeat mode")
                }
                player.shuffleModeEnabled = requireNotNull(call.argument<Boolean>("shuffle"))
                library.smartRadio.setEnabled(call.argument<Boolean>("smartRadio") == true)
                player.rememberMusicMode()
                publish()
            }
        }
    }

    private fun checkHandoff(player: Player, call: MethodCall, index: Int) {
        if (call.argument<Number>("revision")?.toLong() != localQueue.revision ||
            index !in 0 until player.mediaItemCount || index != player.currentMediaItemIndex
        ) {
            throw LibraryFailure("queueChanged", "The playback queue has changed")
        }
    }

    private fun MediaController.rememberMusicMode() {
        preferences.edit().putInt("musicRepeat", repeatMode).putBoolean("musicShuffle", shuffleModeEnabled).apply()
    }

    private fun MediaController.restoreMusicModeIfNeeded() {
        if (currentMediaItem != null && !currentMediaItem?.mediaId.isBroadcast()) return
        repeatMode = if (library.smartRadio.enabled) Player.REPEAT_MODE_OFF else preferences.getInt("musicRepeat", Player.REPEAT_MODE_ALL)
        shuffleModeEnabled = !library.smartRadio.enabled && preferences.getBoolean("musicShuffle", false)
    }

    private fun MediaController.playBroadcast(item: MediaItem, from: Long) {
        if (currentMediaItem != null && !currentMediaItem?.mediaId.isBroadcast()) rememberMusicMode()
        repeatMode = Player.REPEAT_MODE_OFF
        shuffleModeEnabled = false
        setMediaItems(listOf(item), 0, from)
        prepare()
        play()
    }

    private fun String?.isBroadcast(): Boolean =
        EchoRadioStation.isRadio(this) || this?.startsWith("podcast:") == true

    private fun linkItem(args: Map<String, Any?>, useStableUri: Boolean): MediaItem {
        val item = linkTrack(args, useStableUri).toMediaItem()
        val occurrence = args["sourceQueueId"] as? String ?: return item
        require(occurrence.length in 1..128)
        val extras = Bundle(item.mediaMetadata.extras ?: Bundle.EMPTY)
        extras.putString("echoLinkQueueId", occurrence)
        return item.buildUpon().setMediaMetadata(item.mediaMetadata.buildUpon().setExtras(extras).build()).build()
    }

    private fun linkTrack(args: Map<String, Any?>, useStableUri: Boolean): EchoTrackRef {
        val sourceKey = requireNotNull(args["sourceKey"] as? String)
        val trackId = requireNotNull(args["trackId"] as? String)
        val url = requireNotNull(safeLinkGrant(args["url"] as? String))
        require(sourceKey.isNotBlank() && sourceKey.length <= 512 && trackId.isNotBlank() && trackId.length <= 4096)
        val clipStart = requireNotNull(args["clipStartMs"] as? Number).toLong()
        val clipEnd = (args["clipEndMs"] as? Number)?.toLong()
        val startUs = (args["clipStartUs"] as? Number)?.toLong()
        val endUs = (args["clipEndUs"] as? Number)?.toLong()
        if (startUs == null) require(clipStart >= 0 && (clipEnd == null || clipEnd > clipStart))
        else require(startUs >= 0 && (endUs == null || endUs > startUs))
        val source = if (useStableUri) EchoLinkPlaybackUri.persistUri(trackId, sourceKey) else url
        val uri = if (startUs != null && (startUs > 0 || endUs != null)) {
            CueSheetPolicy.contentUri(source, 0, CueClipRangeUs(startUs, endUs))
        } else source
        return EchoTrackRef(
            id = EchoLinkPlaybackUri.mediaId(trackId, sourceKey),
            uri = uri,
            title = requireNotNull(args["title"] as? String),
            artist = requireNotNull(args["artist"] as? String),
            album = args["album"] as? String,
            durationMs = requireNotNull(args["durationMs"] as? Number).toLong().coerceAtLeast(0),
            sourceId = LibrarySource.EchoLink.id,
            clipStartMs = clipStart,
            clipEndMs = clipEnd ?: 0,
        )
    }

    private fun safeLinkGrant(address: String?): String? {
        val url = address?.let(Uri::parse) ?: return null
        return address.takeIf {
            url.scheme in setOf("http", "https") && !url.host.isNullOrBlank() && url.userInfo == null &&
                url.query == null && url.fragment == null && LINK_GRANT_PATH.matches(url.encodedPath.orEmpty())
        }
    }

    @Suppress("UNCHECKED_CAST")
    private suspend fun loadLinkPage(cursor: Map<String, Any?>): EchoLibraryQueuePage {
        val result = kotlinx.coroutines.withTimeoutOrNull(25_000) {
            suspendCancellableCoroutine<Map<*, *>?> { pending ->
                linkStreams.invokeMethod("loadQueuePage", cursor, object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (pending.isActive) pending.resume(result as? Map<*, *>)
                    }
                    override fun error(code: String, message: String?, details: Any?) = success(null)
                    override fun notImplemented() = success(null)
                })
            }
        } ?: throw LibraryFailure("linkUnavailable", "Could not extend the current queue")
        val rows = result["tracks"] as List<Map<String, Any?>>
        require(rows.size <= 16 && rows.all { it["sourceKey"] == cursor["sourceKey"] })
        val next = result["continuation"] as? Map<String, Any?>
        require(next == null || next != cursor && next["sourceKey"] == cursor["sourceKey"])
        return EchoLibraryQueuePage(
            emptyList(), if (next == null) null else suspend { loadLinkPage(next) },
            mediaItems = rows.map { linkItem(it, useStableUri = true) },
        )
    }

    private suspend fun resolveLinkStream(source: String, id: String): String? =
        suspendCancellableCoroutine { continuation ->
            linkStreams.invokeMethod("resolveStream", mapOf("sourceKey" to source, "trackId" to id), object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (continuation.isActive) continuation.resume(safeLinkGrant(result as? String))
                }
                override fun error(code: String, message: String?, details: Any?) = success(null)
                override fun notImplemented() = success(null)
            })
        }

    private suspend fun player(): MediaController = connection.withLock {
        controller?.takeIf { it.isConnected }?.let { return@withLock it }
        val player = kotlinx.coroutines.withTimeoutOrNull(15_000L) { connectController() }
            ?: throw LibraryFailure("playbackUnavailable", "Native media session connection timed out")
        controller = player
        localQueue.changed()
        player.addListener(listener)
        output.enforceDirectSpeed(player)
        player
    }

    private suspend fun connectController(): MediaController {
        val token = SessionToken(context, ComponentName(context, EchoPlaybackService::class.java))
        return suspendCancellableCoroutine { continuation ->
            val future = MediaController.Builder(context, token)
                .setListener(object : MediaController.Listener {
                    override fun onDisconnected(player: MediaController) {
                        if (controller !== player) return
                        controller = null
                        localQueue.changed()
                        player.removeListener(listener)
                        player.release()
                        publish()
                        if (sink != null) scope.launch { connectAndPublish() }
                    }
                })
                .buildAsync()
            continuation.invokeOnCancellation { MediaController.releaseFuture(future) }
            future.addListener({
                if (continuation.isActive) {
                    runCatching { future.get().also { check(it.isConnected) } }.fold(
                        { mediaController -> continuation.resume(mediaController) { _, value, _ -> value.release() } },
                        { error ->
                            MediaController.releaseFuture(future)
                            continuation.resumeWithException(error)
                        },
                    )
                }
            }, { command -> mainHandler.post(command) })
        }
    }

    private suspend fun connectAndPublish() {
        try {
            output // Restore the output preference before the service creates its sink.
            player()
            publish()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            sink?.error("playbackUnavailable", "Native media session unavailable", null)
        }
    }

    private fun cloudKey(player: Player): CloudRetryKey? {
        val id = player.currentMediaItem?.mediaId?.takeIf { it.startsWith("cloud:") } ?: return null
        return CloudRetryKey(id, player.currentMediaItemIndex, localQueue.revision)
    }

    private fun retryCloudPlayback(player: MediaController, key: CloudRetryKey) {
        val position = cloudRetryPoint?.resumePosition(key)
            ?: if (player.isCurrentMediaItemSeekable) player.currentPosition.coerceAtLeast(0) else 0L
        player.seekTo(key.index, position)
        player.prepare()
        player.play()
    }

    private fun Player.selectedAudioFormat() = currentTracks.groups.asSequence()
        .filter { it.type == C.TRACK_TYPE_AUDIO }
        .mapNotNull { group -> (0 until group.length).firstOrNull(group::isTrackSelected)?.let(group::getTrackFormat) }
        .firstOrNull()

    private fun publish() {
        val player = controller?.takeIf { it.isConnected }
        observeEngine(EchoPlaybackProcessRuntime.enginePolicyOrNull()?.boundPlayer())
        if (player != null && observedEngine?.awaitingShuffleConfirmation(player) == true) return
        val item = player?.currentMediaItem
        if (player != null) folderResume.record(item, player.currentPosition)
        val cloud = player?.let(::cloudKey)
        val error = player?.playerError
        if (cloud == null) cloudRetryPoint = null
        else if (player != null && error == null && player.playbackState == Player.STATE_READY) {
            cloudRetryPoint = CloudRetryPoint(cloud, player.currentPosition, player.isCurrentMediaItemSeekable)
        }
        val target = sink ?: return
        val metadata = item?.mediaMetadata
        val sourceAudio = player?.selectedAudioFormat()
        val correctedWavPack = sourceAudio?.sampleMimeType == MimeTypes.AUDIO_RAW &&
            sourceAudio?.containerMimeType == "audio/x-wavpack"
        val radio = player?.radioNowPlaying()
        val pluginMedia = PluginSourceMedia.from(item)
        val playing = player?.isPlaying == true
        val cloudError = if (cloud != null && error != null) {
            val bound = EchoPlaybackProcessRuntime.enginePolicyOrNull()?.boundPlayer()
            val cause = bound?.takeIf { it.currentMediaItem?.mediaId == cloud.mediaId && it.currentMediaItemIndex == cloud.index }?.playerError
            cloudPlaybackFailure(cause ?: error) ?: CloudPlaybackFailure.Unavailable
        } else null
        val transition = EchoPlaybackProcessRuntime.autoMixStatus.value.takeIf { player != null }
        val shufflePlayer = observedEngine?.takeIf {
            item != null && player.shuffleModeEnabled && it.shuffleModeEnabled &&
                it.currentMediaItem?.mediaId == item.mediaId &&
                it.currentMediaItem?.queueContext()?.entryId == item.queueContext()?.entryId
        }
        val shufflePrevious = shufflePlayer?.shufflePreviousIndex()
        val shuffleControls = shufflePlayer?.toPlaybackControlsState(shufflePrevious)
        val shuffledNextIndex = shufflePlayer?.nextMediaItemIndex?.takeIf { it in 0 until shufflePlayer.mediaItemCount }
        val shuffledNext = shuffledNextIndex?.let { shufflePlayer.getMediaItemAt(it) }
        val nextMetadata = shuffledNext?.mediaMetadata
        val navidromeSong = item?.takeIf { it.mediaId.startsWith("cloud:${MobileNavidrome.prefix}") }
            ?.let { NavidromeMedia.from(it.toEchoTrackRef().uri) }
        val parameters = player?.playbackParameters ?: PlaybackParameters.DEFAULT
        target.success(output.deviceStatus(playing) + mapOf(
            "trackId" to item?.mediaId,
            "playlistId" to item?.queueContext()?.source?.takeIf { it.startsWith(PlaylistSource) }?.removePrefix(PlaylistSource),
            "playlistMemberId" to item?.queueContext()?.sourceTrackId?.toLongOrNull(),
            "queueRevision" to localQueue.revision,
            "shuffleRevision" to localQueue.shuffleRevision(shufflePlayer),
            "abLoop" to EchoPlaybackProcessRuntime.abLoop.value.takeIf { it.active && it.trackId == item?.mediaId }
                ?.let { mapOf("startMs" to it.startMs, "endMs" to it.endMs) },
            "repeat" to when (player?.repeatMode) {
                Player.REPEAT_MODE_ONE -> "one"
                Player.REPEAT_MODE_ALL -> "all"
                Player.REPEAT_MODE_OFF -> "off"
                else -> null
            },
            "shuffle" to player?.shuffleModeEnabled,
            "smartRadioSupported" to true,
            "smartRadio" to (library.smartRadio.enabled && player != null && player.repeatMode == Player.REPEAT_MODE_OFF &&
                !player.shuffleModeEnabled && !item?.mediaId.isBroadcast()),
            "smartRadioLoading" to library.smartRadio.loading,
            "smartRadioStrategy" to library.smartRadio.rules.strategy.name,
            "queueIndex" to player?.currentMediaItemIndex,
            "previousTitle" to (shufflePlayer ?: player)?.let { engine ->
                (shufflePrevious ?: engine.previousMediaItemIndex).takeIf {
                    shuffleControls?.canSkipPrevious != false && it in 0 until engine.mediaItemCount
                }
                    ?.let { engine.getMediaItemAt(it).mediaMetadata.title?.toString() }
            },
            "nextTitle" to (shufflePlayer ?: player)?.let { engine ->
                engine.nextMediaItemIndex.takeIf {
                    it in 0 until engine.mediaItemCount &&
                        (!EchoPlaybackProcessRuntime.queuePaging.value || engine.shuffleModeEnabled ||
                            it > engine.currentMediaItemIndex)
                }
                    ?.let { engine.getMediaItemAt(it).mediaMetadata.title?.toString() }
            },
            "upcoming" to player?.let { localQueue.upcoming(it, EchoPlaybackProcessRuntime.queuePaging.value) },
            "sleepTimerMinutes" to when (EchoPlaybackProcessRuntime.sleepTimerMode) {
                EchoSleepTimerMode.Off -> 0
                EchoSleepTimerMode.EndOfTrack -> -1
                EchoSleepTimerMode.Timed -> EchoPlaybackProcessRuntime.sleepTimerRequestedMinutes ?: 0
            },
            "navidromeSong" to navidromeSong?.toChannel(),
            "remoteCover" to cloudArtworkResource(metadata?.artworkUri?.toString()),
            "linkTrackId" to item?.mediaId?.let(EchoLinkPlaybackUri::trackIdFromMediaId),
            "linkSourceKey" to item?.mediaId?.let { EchoLinkPlaybackUri.sourceKey(it, "") },
            "localTagsUpdated" to (metadata?.hasUpdatedLocalTags() == true),
            "tagTrackNumber" to metadata?.trackNumber,
            "tagDiscNumber" to metadata?.discNumber,
            "tagYear" to metadata?.recordingYear,
            "title" to (radio?.title ?: metadata?.title?.toString()),
            "artist" to (radio?.artist ?: metadata?.artist?.toString()),
            "album" to metadata?.albumTitle?.toString(),
            "hasArtwork" to (metadata?.artworkUri != null || pluginMedia?.artworkUrl != null || localArtworkTrack(item?.mediaId)),
            // Restored radio and podcast items carry a web cover that Flutter loads itself.
            "artworkUrl" to metadata?.artworkUri?.toString()?.takeIf {
                item?.mediaId.isBroadcast() && (it.startsWith("https://") || it.startsWith("http://"))
            },
            "sourceMetadataReady" to (pluginMedia != null),
            "sourceMimeType" to (if (correctedWavPack) "audio/x-wavpack" else
                sourceAudio?.sampleMimeType ?: item?.localConfiguration?.mimeType),
            "sourceSampleRateHz" to sourceAudio?.sampleRate?.takeIf { it > 0 },
            "decoderName" to (if (correctedWavPack) "libwavpack" else
                EchoPlaybackProcessRuntime.audioPipelineState.diagnostics.value.decoder.name.takeIf { sourceAudio != null }),
            "playing" to playing,
            "buffering" to (player?.playbackState == Player.STATE_BUFFERING && player.playWhenReady),
            "ended" to (player?.playbackState == Player.STATE_ENDED),
            "positionMs" to (player?.currentPosition?.coerceAtLeast(0) ?: 0),
            "durationMs" to (if (EchoRadioStation.isRadio(item?.mediaId)) 0L else
                player?.duration?.takeIf { it > 0 } ?: metadata?.durationMs ?: 0L),
            "speed" to (if (output.speedLocked) 1.0 else parameters.speed.toDouble()),
            "speedLocked" to output.speedLocked,
            "nightcore" to (if (parameters.speed == 1f) preferences.getBoolean("nightcore", false)
                else parameters.pitch == parameters.speed),
            "hasNext" to (EchoPlaybackProcessRuntime.queuePaging.value ||
                (shuffleControls?.canSkipNext ?: (player?.hasNextMediaItem() == true || library.smartRadio.canAdvance()))),
            "hasPrevious" to (shuffleControls?.canSkipPrevious ?: (player?.hasPreviousMediaItem() == true)),
            "shuffledNextIndex" to shuffledNextIndex,
            "shuffledNext" to shuffledNext?.let {
                mapOf(
                    "id" to it.mediaId,
                    "title" to nextMetadata?.title?.toString(),
                    "artist" to nextMetadata?.artist?.toString(),
                    "album" to nextMetadata?.albumTitle?.toString(),
                    "durationMs" to (nextMetadata?.durationMs ?: 0L),
                )
            },
            "smartTransitionStage" to transition?.stage?.name?.lowercase(),
            "smartTransitionReason" to transition?.reason,
            "error" to (cloudError?.code ?: error?.errorCodeName),
        ))
    }

    companion object {
        private const val PlaybackPreferences = "echo_mobile_playback"
        private const val ShuffleModeKey = "shuffleRule"
        private const val ShuffleRecentCountKey = "shuffleRecentCount"
        private val LINK_GRANT_PATH = Regex("^/echo-link/media/[A-Za-z0-9_-]+$")

        /** Bundled station covers are a few dozen KiB; the cap keeps the binder transaction small. */
        private const val RadioArtworkMaxBytes = 256 * 1024

        fun restoreShuffleRule(context: Context) {
            val preferences = context.getSharedPreferences(PlaybackPreferences, Context.MODE_PRIVATE)
            val modeId = preferences.getString(ShuffleModeKey, null)
            val mode = EchoShuffleMode.entries.firstOrNull { it.id == modeId } ?: return
            applyShuffleRule(mode, preferences.getInt(ShuffleRecentCountKey, 25))
        }

        private fun applyShuffleRule(mode: EchoShuffleMode, recentCount: Int) {
            val options = EchoPlaybackRuntimeOptionsStore.options.value.shuffleOptions
            EchoPlaybackRuntimeOptionsStore.setShuffleOptions(options.copy(mode = mode, libraryWideRecentCount = recentCount))
        }
    }
}
