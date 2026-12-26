package app.echo.platform

import android.content.Context
import android.os.SystemClock
import app.echo.android.connect.EchoCastMediaStatus
import app.echo.android.connect.EchoChromecastCastPolicy
import app.echo.android.connect.EchoChromecastClient
import app.echo.android.connect.EchoDlnaCastPolicy
import app.echo.android.connect.EchoDlnaClient
import app.echo.android.connect.EchoLanCastFollowPolicy
import app.echo.android.connect.EchoLanRendererBrowser
import app.echo.android.connect.EchoLinkCastBlockReason
import app.echo.android.connect.EchoLinkCastPlan
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.connect.EchoLinkCastServer
import app.echo.android.connect.EchoLinkCastSourceTrack
import app.echo.android.connect.EchoLinkDiscoveryState
import app.echo.android.connect.EchoLinkLanAddresses
import app.echo.android.connect.EchoWifiTransferAddresses
import app.echo.android.connect.hasEchoLocalNetworkAccess
import app.echo.android.model.connect.EchoLanRenderer
import app.echo.android.model.connect.EchoLanRendererKind
import app.echo.android.model.connect.EchoRemoteStreamItem
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * 局域网 DLNA / Chromecast 投放。沿用旧 ECHOAndroid `EchoLinkSession` 的流程：
 * 本机 HTTP 服务按令牌发布播放队列中的音频，渲染器拉流；DLNA 每秒轮询进度并预置下一首，
 * Chromecast 由读线程推送状态。投放期间本机播放暂停，前台服务保持网络与 CPU。
 */
internal class EchoCastChannel(
    private val context: Context,
    library: LocalLibrary,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    private val selectQueue: suspend (String, Long, Int?) -> LanCastQueue,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "app.echo.platform/cast")
    private val events = EventChannel(messenger, "app.echo.platform/cast/events")
    private var sink: EventChannel.EventSink? = null
    private var watch: Job? = null
    private val browser by lazy { EchoLanRendererBrowser(context) }
    private val catalog = library.sharedTracks()
    private val media = LanCastMedia(context)
    private val dlna = EchoDlnaClient()
    private val chromecast = EchoChromecastClient()
    private val outputLock = Mutex()

    private var server: EchoLinkCastServer? = null
    private var renderer: EchoLanRenderer? = null
    private var items: List<EchoRemoteStreamItem> = emptyList()
    private var tracks: List<EchoLinkCastSourceTrack> = emptyList()
    private var index = 0
    private var paused = false
    private var playing = false
    private var durationMs = 0L
    private var volume: Float? = null
    private var positionMs = 0L
    private var lastAdvance = 0L
    private var follow: Job? = null

    init {
        channel.setMethodCallHandler(this)
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
                watch?.cancel()
                watch = scope.launch {
                    combine(browser.devices, browser.state) { _, _ -> Unit }.collect { emit() }
                }
            }

            override fun onCancel(arguments: Any?) {
                sink = null
                watch?.cancel()
                watch = null
            }
        })
        chromecast.onMediaStatus = { status -> scope.launch { onChromecastStatus(status) } }
        chromecast.onVolume = { level -> scope.launch { volume = level; emit() } }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "scan" -> {
                if (browser.state.value == EchoLinkDiscoveryState.Idle) browser.start() else browser.restart()
                result.success(null)
            }
            "stopScan" -> {
                browser.stop()
                result.success(null)
            }
            "cast" -> scope.launch {
                try {
                    outputLock.withLock {
                        checkLanAccess()
                        val selection = call.argument<String>("trackId")?.let {
                            selectQueue(it, requireNotNull(call.argument<Number>("queueRevision")).toLong(), call.argument<Int>("queueIndex"))
                        }
                        cast(
                            rendererId = requireNotNull(call.argument<String>("rendererId")),
                            selection = selection,
                            position = selection?.positionMs ?: call.argument<Number>("positionMs")?.toLong() ?: 0L,
                        )
                    }
                    result.success(null)
                } catch (error: CastFailure) {
                    result.error(error.code, error.message, null)
                } catch (error: LibraryFailure) {
                    result.error(error.code, error.message, null)
                } catch (error: Exception) {
                    result.error("castFailed", error.message ?: error.javaClass.simpleName, null)
                }
            }
            "playPause" -> { playPause(); result.success(null) }
            "skip" -> { skip(call.argument<Int>("delta") ?: 1); result.success(null) }
            "seek" -> { seek(call.argument<Number>("positionMs")?.toLong() ?: 0L); result.success(null) }
            "setVolume" -> { setVolume(call.argument<Double>("volume")?.toFloat() ?: 0f); result.success(null) }
            "stop" -> scope.launch {
                stopCasting()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private class CastFailure(val code: String, message: String) : Exception(message)

    private fun checkLanAccess() {
        if (!context.hasEchoLocalNetworkAccess()) throw CastFailure("localNetworkPermission", "Local network permission is required")
    }

    private suspend fun cast(rendererId: String, selection: LanCastQueue?, position: Long) {
        val target = browser.devices.value.firstOrNull { it.id == rendererId }
            ?: throw CastFailure("rendererMissing", "Renderer is no longer on the network")
        val sources = when (val plan = selection?.plan) {
            null -> tracks
            is EchoLinkCastPlan.LocalHttp -> plan.tracks
            is EchoLinkCastPlan.HandoffPcLibrary -> throw CastFailure("unsupportedSource", "Use Echo Link for PC library playback")
            is EchoLinkCastPlan.Blocked -> throw when (plan.reason) {
                EchoLinkCastBlockReason.EmptyQueue -> CastFailure("nothingToCast", "No track to cast")
                EchoLinkCastBlockReason.ClippedTrack -> CastFailure("clippedTrack", "The queue contains a clipped track")
                EchoLinkCastBlockReason.UnsupportedSource -> CastFailure("unsupportedSource", "The source cannot be cast")
            }
        }
        if (sources.isEmpty()) throw CastFailure("nothingToCast", "No track to cast")
        val first = if (selection == null) index else 0
        val host = withContext(Dispatchers.IO) {
            EchoWifiTransferAddresses.ipv4(context) ?: EchoLinkLanAddresses.ipv4(context)
        }
            ?: throw CastFailure("noLan", "Phone is not on a local network")
        val listener = EchoLinkCastServer(openBody = media, allowedPeerHost = { target.host })
        var startedTarget = false
        val published: List<EchoRemoteStreamItem>
        try {
            published = withContext(Dispatchers.IO) {
                val indexed = sources.filter { EchoLinkCastPolicy.isLocalFileUri(it.uri) }.distinctBy { it.id }
                    .associate { source -> source.id to catalog.track(source.id)?.let(::sharedPublication) }
                if (sources.any { indexed[it.id]?.sourceRange != null && !it.canRenderCue() }) {
                    throw CastFailure("clippedTrack", "The queue contains a clipped track")
                }
                // Preflight just the first movement. Remaining movements are opened on demand.
                val selected = sources[first]
                if (selected.canRenderCue()) {
                    val uri = selected.castPublication(target.host, indexed[selected.id]).uri
                    media.open(uri, 0)?.close() ?: throw CastFailure("unsupportedFormat", "Cannot prepare this CUE movement")
                }
                val port = listener.start()
                listener.publish(
                    sources.map { it.castPublication(target.host, indexed[it.id]) },
                    host,
                    port,
                )
            }
            val current = published[first]
            val rejected = when (target.kind) {
                EchoLanRendererKind.Chromecast -> EchoChromecastCastPolicy.rejectReason(target, current)
                EchoLanRendererKind.Dlna -> EchoDlnaCastPolicy.rejectReason(target, current)
            }
            if (rejected != null) throw CastFailure("unsupportedFormat", rejected.code)
            if (selection?.isCurrent?.invoke() == false) throw CastFailure("queueChanged", "The playback queue has changed")
            stopRenderer()
            release()
            startedTarget = true
            withContext(Dispatchers.IO) {
                when (target.kind) {
                    EchoLanRendererKind.Chromecast -> chromecast.play(target, current, position)
                    EchoLanRendererKind.Dlna -> dlna.play(target, current, position, published.getOrNull(first + 1))
                }
            }
            if (selection?.isCurrent?.invoke() == false) throw CastFailure("queueChanged", "The playback queue has changed")
            EchoPhoneSharingService.retain(context, OWNER) { scope.launch { stopCasting(stopService = false) } }
        } catch (error: Exception) {
            listener.stop()
            if (startedTarget) {
                withContext(Dispatchers.IO) { stopTarget(target) }
                runCatching { chromecast.close() }
            }
            throw error
        }
        selection?.pause?.invoke()
        server = listener
        renderer = target
        items = published
        tracks = sources
        index = first
        paused = false
        playing = true
        durationMs = published[first].durationMs
        volume = null
        sample(position)
        lastAdvance = SystemClock.elapsedRealtime()
        follow?.cancel()
        follow = scope.launch {
            if (target.kind == EchoLanRendererKind.Chromecast) followChromecast(target) else followDlna(target)
        }
        emit()
    }

    private fun playPause() {
        val target = renderer ?: return
        scope.launch {
            outputLock.withLock {
                if (renderer !== target) return@withLock
                val pause = playing
                val ok = withContext(Dispatchers.IO) {
                    runCatching {
                        when (target.kind) {
                            EchoLanRendererKind.Chromecast -> chromecast.togglePause()
                            EchoLanRendererKind.Dlna -> if (pause) dlna.pause(target) else dlna.resume(target)
                        }
                    }.isSuccess
                }
                if (ok && renderer === target) {
                    paused = pause
                    playing = !pause
                    emit()
                }
            }
        }
    }

    private fun skip(delta: Int) {
        val target = renderer ?: return
        scope.launch {
            outputLock.withLock {
                if (renderer !== target) return@withLock
                val next = index + delta
                val item = items.getOrNull(next) ?: return@withLock
                val following = items.getOrNull(next + 1)
                lastAdvance = SystemClock.elapsedRealtime()
                val ok = withContext(Dispatchers.IO) {
                    runCatching {
                        when (target.kind) {
                            EchoLanRendererKind.Chromecast -> chromecast.playNext(item)
                            EchoLanRendererKind.Dlna -> dlna.play(target, item, 0L, following)
                        }
                    }.isSuccess
                }
                if (ok && renderer === target) {
                    index = next
                    paused = false
                    playing = true
                    durationMs = item.durationMs
                    sample(0L)
                    emit()
                }
            }
        }
    }

    private fun seek(position: Long) {
        val target = renderer ?: return
        val clamped = position.coerceAtLeast(0L)
        sample(clamped)
        emit()
        scope.launch {
            outputLock.withLock {
                if (renderer !== target) return@withLock
                withContext(Dispatchers.IO) {
                    runCatching {
                        when (target.kind) {
                            EchoLanRendererKind.Chromecast -> chromecast.seek(clamped)
                            EchoLanRendererKind.Dlna -> dlna.seek(target, clamped)
                        }
                    }
                }
            }
        }
    }

    private fun setVolume(level: Float) {
        val target = renderer ?: return
        val next = level.coerceIn(0f, 1f)
        volume = next
        emit()
        scope.launch {
            outputLock.withLock {
                if (renderer !== target) return@withLock
                withContext(Dispatchers.IO) {
                    runCatching {
                        when (target.kind) {
                            EchoLanRendererKind.Chromecast -> chromecast.setVolume(next)
                            EchoLanRendererKind.Dlna -> dlna.setVolume(target, (next * 100f).roundToInt())
                        }
                    }
                }
            }
        }
    }

    fun adjustVolume(delta: Float): Boolean {
        val current = volume ?: return false
        if (renderer == null) return false
        setVolume(current + delta)
        return true
    }

    /** DLNA 没有推送：每秒拉进度和传输状态，音量每 10 秒拉一次。 */
    private suspend fun followDlna(target: EchoLanRenderer) {
        var wasPlaying = true
        var lastPosition = 0L
        var polls = 0
        while (renderer === target) {
            val info = withContext(Dispatchers.IO) { runCatching { dlna.positionInfo(target) }.getOrNull() }
            val state = withContext(Dispatchers.IO) { runCatching { dlna.transportState(target) }.getOrNull() }
            if (renderer !== target) return
            if (polls % 10 == 0 && target.renderingControl != null) {
                withContext(Dispatchers.IO) { runCatching { dlna.volume(target) }.getOrNull() }
                    ?.let { volume = it / 100f }
            }
            polls += 1
            val advancedTo = EchoLanCastFollowPolicy.indexForTrackUri(items, index, info?.trackUri)
            if (advancedTo != null) {
                // 渲染器按 SetNextAVTransportURI 自行切歌：同步索引，再预置下一首。
                index = advancedTo
                lastAdvance = SystemClock.elapsedRealtime()
                playing = true
                durationMs = info?.durationMs?.takeIf { it > 0L } ?: items[advancedTo].durationMs
                sample(info?.positionMs ?: 0L)
                emit()
                items.getOrNull(advancedTo + 1)?.let { next ->
                    withContext(Dispatchers.IO) { runCatching { dlna.setNext(target, next) } }
                }
                wasPlaying = true
                lastPosition = info?.positionMs ?: 0L
                delay(POLL_MS)
                continue
            }
            val duration = info?.durationMs?.takeIf { it > 0L } ?: durationMs
            val inGrace = SystemClock.elapsedRealtime() - lastAdvance < EchoLanCastFollowPolicy.ADVANCE_GRACE_MS
            if (!inGrace && EchoLanCastFollowPolicy.dlnaTrackEnded(state, wasPlaying, paused, lastPosition, duration)) {
                if (items.getOrNull(index + 1) != null) skip(1) else { playing = false; emit() }
                wasPlaying = false
                delay(POLL_MS)
                continue
            }
            if (state != null) {
                playing = EchoLanCastFollowPolicy.isDlnaPlaying(state)
                paused = state == "PAUSED_PLAYBACK"
                wasPlaying = playing
            }
            durationMs = duration
            info?.positionMs?.let { position ->
                lastPosition = position
                sample(position)
            }
            emit()
            delay(POLL_MS)
        }
    }

    /** Chromecast 状态由读线程推来；这里只保持会话。进度由 Flutter 按时间锚点推算。 */
    private suspend fun followChromecast(target: EchoLanRenderer) {
        while (renderer === target) {
            if (!chromecast.isActive()) {
                release()
                return
            }
            delay(POLL_MS * 5)
        }
    }

    private fun onChromecastStatus(status: EchoCastMediaStatus) {
        val target = renderer ?: return
        if (target.kind != EchoLanRendererKind.Chromecast) return
        if (status.playerState == "CLOSED") {
            release()
            return
        }
        val inGrace = SystemClock.elapsedRealtime() - lastAdvance < EchoLanCastFollowPolicy.ADVANCE_GRACE_MS
        if (status.finished && !inGrace) {
            if (items.getOrNull(index + 1) != null) skip(1) else { playing = false; emit() }
            return
        }
        if (status.playerState != null) {
            playing = status.isPlaying
            paused = !playing
        }
        status.durationMs?.takeIf { it > 0L }?.let { durationMs = it }
        status.positionMs?.let(::sample)
        emit()
    }

    private fun sample(position: Long) {
        positionMs = position.coerceAtLeast(0L)
    }

    private suspend fun stopCasting(stopService: Boolean = true) = outputLock.withLock {
        stopRenderer()
        release(stopService)
    }

    private suspend fun stopRenderer() {
        val target = renderer ?: return
        follow?.cancel()
        withContext(Dispatchers.IO) { stopTarget(target) }
    }

    private fun stopTarget(target: EchoLanRenderer) {
        runCatching {
            when (target.kind) {
                EchoLanRendererKind.Chromecast -> chromecast.stop()
                EchoLanRendererKind.Dlna -> dlna.stop(target)
            }
        }
    }

    private fun release(stopService: Boolean = true) {
        follow?.cancel()
        follow = null
        runCatching { chromecast.close() }
        server?.stop()
        server = null
        val wasActive = renderer != null
        renderer = null
        items = emptyList()
        tracks = emptyList()
        index = 0
        paused = false
        playing = false
        durationMs = 0L
        volume = null
        positionMs = 0L
        if (stopService) EchoPhoneSharingService.release(context, OWNER)
        if (wasActive) emit()
    }

    private fun emit() {
        val events = sink ?: return
        val active = renderer?.let { target ->
            val item = items.getOrNull(index)
            mapOf(
                "id" to target.id,
                "name" to target.name,
                "kind" to target.kind.wire,
                "index" to index,
                "count" to items.size,
                "trackId" to item?.id,
                "title" to item?.title,
                "artist" to item?.artist,
                "album" to item?.album,
                "localArtwork" to (item?.artworkUrl != null),
                "playing" to playing,
                "positionMs" to positionMs,
                "durationMs" to durationMs,
                "volume" to volume?.toDouble(),
            )
        }
        events.success(
            mapOf(
                "scanning" to (browser.state.value == EchoLinkDiscoveryState.Searching),
                "permissionRequired" to !context.hasEchoLocalNetworkAccess(),
                "devices" to browser.devices.value.map { device ->
                    mapOf(
                        "id" to device.id,
                        "name" to device.name,
                        "host" to device.host,
                        "kind" to device.kind.wire,
                        "model" to listOfNotNull(device.manufacturer, device.model).joinToString(" ").ifBlank { null },
                    )
                },
                "active" to active,
            ),
        )
    }

    fun close() {
        channel.setMethodCallHandler(null)
        events.setStreamHandler(null)
        watch?.cancel()
        sink = null
        if (renderer != null) {
            val target = renderer
            scope.launch(Dispatchers.IO) {
                runCatching {
                    if (target?.kind == EchoLanRendererKind.Chromecast) chromecast.stop() else target?.let(dlna::stop)
                }
            }
        }
        release()
        browser.stop()
    }

    private val EchoLanRendererKind.wire: String
        get() = if (this == EchoLanRendererKind.Chromecast) "chromecast" else "dlna"

    private companion object {
        const val OWNER = "lan-cast"
        const val POLL_MS = 1_000L
    }
}
