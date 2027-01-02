package app.echo.platform.widget

import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoPlaybackSurfaceSnapshot
import app.echo.android.playback.toEchoTrackRef
import app.echo.platform.LocalLibrary
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.math.abs

/**
 * One per process. Reads this phone's playback from the media service, takes lyrics, cover hue and
 * remote PC playback from the app, and redraws the widgets. While interactive it wakes every 15 s for the
 * progress line, or at the next lyric line when a lyrics widget is placed; elapsed time ticks on the
 * launcher's own chronometer.
 */
@UnstableApi
internal class EchoWidgetRuntime private constructor(private val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val manager = AppWidgetManager.getInstance(context)
    private val handler = Handler(Looper.getMainLooper())
    private val tick = Runnable {
        scheduledPausedRetry?.let { pausedRetryUsed = it }
        scheduledPausedRetry = null
        requestRender()
    }
    private val renders = Mutex()
    private var pending: Job? = null
    private var forceNext = false
    private var renderRevision = 0L
    private var scheduledPausedRetry: ArtworkKey? = null
    private var pausedRetryUsed: ArtworkKey? = null
    private var watchingScreen = false
    private var interactive = true
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!watchingScreen) return
            val awake = intent.action == Intent.ACTION_SCREEN_ON
            if (interactive == awake) return
            interactive = awake
            if (awake) {
                requestRender()
            } else {
                handler.removeCallbacks(tick)
                scheduledPausedRetry = null
                pending?.cancel()
                // Discard a render that is still waiting for artwork.
                renderRevision++
            }
        }
    }

    private fun watchScreen(placed: Boolean) {
        if (watchingScreen == placed) return
        if (placed) {
            ContextCompat.registerReceiver(context, screen, IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
            }, ContextCompat.RECEIVER_NOT_EXPORTED)
            interactive = context.getSystemService(PowerManager::class.java).isInteractive
        } else {
            context.unregisterReceiver(screen)
            interactive = true
        }
        watchingScreen = placed
    }

    private var surface: EchoPlaybackSurfaceSnapshot? = null
    var lyricsPlacementChanged: ((Boolean) -> Unit)? = null
    var appearanceChanged: ((EchoWidgetAppearance) -> Unit)? = null
    fun lyricsPlaced() = manager.getAppWidgetIds(ComponentName(context, EchoLyricsWidget::class.java)).isNotEmpty()

    private var appearance: EchoWidgetAppearance = EchoWidgetAppearance.load(context)
    fun currentAppearance(): EchoWidgetAppearance = appearance
    fun isAppearanceEditedByWidget(): Boolean = EchoWidgetAppearance.isEditedByWidget(context)

    fun setAppearance(next: EchoWidgetAppearance, notifyApp: Boolean = false) {
        val normalized = EchoWidgetAppearance(
            background = EchoWidgetAppearance.normalizeBackground(next.background),
            theme = EchoWidgetAppearance.normalizeTheme(next.theme),
        )
        EchoWidgetAppearance.save(context, normalized, editedByWidget = notifyApp)
        if (appearance != normalized) {
            appearance = normalized
            if (notifyApp) appearanceChanged?.invoke(normalized)
        }
        requestRender(force = true)
    }

    private var surfaceRate = 1.0
    private var surfaceAt = SystemClock.elapsedRealtime()
    private var lyrics: EchoWidgetLyrics? = null
    private val hues = LinkedHashMap<String, Float>()
    private var remote: EchoWidgetModel? = null
    private var remoteCommands: ((String, Int) -> Unit)? = null
    private var row: Triple<String, LibraryTrackEntity?, Boolean?>? = null
    private var drawn: DrawnWidget? = null

    private data class DrawnWidget(
        val model: EchoWidgetModel,
        val cover: Bitmap?,
        val thumbs: List<Bitmap?>,
        val appearance: EchoWidgetAppearance,
    )
    private data class ArtworkKey(val mediaId: String?, val source: String?)

    init {
        scope.launch { EchoPlaybackProcessRuntime.surface.collect(::onSurface) }
        context.registerComponentCallbacks(object : ComponentCallbacks {
            override fun onConfigurationChanged(newConfig: Configuration) {
                // Text colours carry both themes on Android 12+, but drawn covers and older launchers need a redraw.
                requestRender(force = true)
            }

            @Deprecated("Required by ComponentCallbacks")
            override fun onLowMemory() = Unit
        })
    }

    // ---- inputs ----

    private fun onSurface(next: EchoPlaybackSurfaceSnapshot) {
        val previous = surface
        val now = SystemClock.elapsedRealtime()
        val player = EchoPlaybackProcessRuntime.enginePolicyOrNull()?.boundPlayer()
        val rate = player?.takeIf { it.applicationLooper == Looper.myLooper() }?.playbackParameters?.speed?.toDouble() ?: 1.0
        val rateChanged = rate != surfaceRate
        val expected = previous?.let { if (it.isPlaying) it.positionMs + ((now - surfaceAt) * surfaceRate).toLong() else it.positionMs } ?: 0
        surfaceRate = rate
        surface = next
        surfaceAt = now
        if (remote != null) return
        val changed = previous == null || previous.copy(positionMs = 0) != next.copy(positionMs = 0)
        if (changed || rateChanged || abs(next.positionMs - expected) > 2_500) requestRender()
    }

    /** Lyrics and cover hue for [trackId], from the app. Null [lines] keeps lyrics already pushed. */
    fun setTrack(trackId: String, hue: Float?, lines: List<EchoWidgetLyricLine>?) {
        if (hue != null) {
            hues.remove(trackId)
            hues[trackId] = EchoWidgetArt.inRange(hue)
            while (hues.size > 16) hues.remove(hues.keys.first())
        }
        if (lines != null) lyrics = EchoWidgetLyrics(trackId, lines.filter { it.text.isNotBlank() }.sortedBy { it.atMs })
        requestRender()
    }

    fun setRemote(model: EchoWidgetModel?) {
        remote = model
        requestRender()
    }

    /** Remote buttons go back to the app while its engine is attached; detaching ends remote mode here. */
    fun bindRemoteCommands(sink: ((String, Int) -> Unit)?) {
        remoteCommands = sink
        if (sink == null && remote != null) setRemote(null)
    }

    fun handle(action: String?, index: Int, done: () -> Unit) {
        scope.launch {
            try {
                val target = remote
                if (target != null) {
                    remoteCommands?.invoke(action.orEmpty(), index)
                    if (action == EchoWidgetActions.Toggle) {
                        val now = SystemClock.elapsedRealtime()
                        remote = target.copy(playing = !target.playing, positionMs = target.positionAt(now), observedAt = now)
                    }
                } else if (action == EchoWidgetActions.Favorite) {
                    toggleFavorite()
                } else {
                    val command = when (action) {
                        EchoWidgetActions.Toggle -> EchoWidgetCommand.Toggle
                        EchoWidgetActions.Next -> EchoWidgetCommand.Next
                        EchoWidgetActions.Previous -> EchoWidgetCommand.Previous
                        EchoWidgetActions.Repeat -> EchoWidgetCommand.Repeat
                        EchoWidgetActions.PlayAt -> EchoWidgetCommand.PlayAt(index)
                        else -> null
                    }
                    if (command != null) {
                        EchoWidgetCommands.execute(context, command)
                    }
                }
                pending?.cancel()
                renderRevision++
                render()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
            } finally {
                done()
            }
        }
    }

    // ---- drawing ----

    fun requestRender(force: Boolean = false) {
        forceNext = forceNext || force
        if (!interactive) return
        renderRevision++
        pending?.cancel()
        pending = scope.launch {
            delay(80)
            render()
        }
    }

    /**
     * Draws before returning, for broadcasts that must finish within their time limit.
     * [force] redraws everything, as a newly placed or resized widget has nothing to merge into.
     */
    fun renderNow(force: Boolean = false, done: (() -> Unit)? = null) {
        forceNext = forceNext || force
        renderRevision++
        pending?.cancel()
        scope.launch {
            try {
                render()
            } finally {
                done?.invoke()
            }
        }
    }

    private suspend fun render() = renders.withLock {
        val targets = EchoWidgetKind.entries.mapNotNull { kind ->
            manager.getAppWidgetIds(ComponentName(context, kind.provider)).takeIf { it.isNotEmpty() }?.let { kind to it }
        }
        watchScreen(targets.isNotEmpty())
        if (targets.isEmpty()) {
            handler.removeCallbacks(tick)
            scheduledPausedRetry = null
            pausedRetryUsed = null
            drawn = null
            return@withLock
        }
        if (!interactive) return@withLock
        val revision = renderRevision
        val kinds = targets.map { it.first }.toSet()
        var model = remote ?: local()
        val currentArt = if (model.idle || model.remote) null else EchoWidgetArt.cover(context, model.artworkUri, model.playUri)
        val queueArt = if (EchoWidgetKind.Large in kinds && !model.remote && !model.idle) {
            model.queue.take(2).map { EchoWidgetArt.thumb(context, it.artworkUri, it.playUri) }
        } else emptyList()
        // A newer track or mode may arrive while the cover is decoded off the main thread.
        if (revision != renderRevision) return@withLock
        val cover = currentArt?.image
        val thumbs = queueArt.map { it?.image }
        if (!model.remote) {
            model = model.copy(hue = model.mediaId?.let(hues::get) ?: cover?.let(EchoWidgetArt::hue) ?: EchoWidgetModel.DefaultHue)
        }
        val now = SystemClock.elapsedRealtime()
        val lyricState = if (EchoWidgetKind.Lyrics in kinds) lyrics.stateFor(model, now) else EchoWidgetLyricState.Idle
        val night = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        val visual = DrawnWidget(model.visualKey(), cover, thumbs, appearance)
        val full = forceNext || visual != drawn
        forceNext = false
        if (full) {
            val views = EchoWidgetViews(context, model, cover, thumbs, lyricState, night, now, appearance)
            targets.forEach { (kind, ids) -> manager.updateAppWidget(ids, views.full(kind)) }
            drawn = visual
        } else {
            val views = EchoWidgetViews(context, model, null, emptyList(), lyricState, night, now, appearance)
            targets.forEach { (kind, ids) -> views.partial(kind)?.let { manager.partiallyUpdateAppWidget(ids, it) } }
        }
        val artworkRetryAt = (listOf(currentArt) + queueArt).mapNotNull { it?.retryAt }.minOrNull()
        schedule(model, lyricState, kinds, now, artworkRetryAt)
    }

    private fun schedule(model: EchoWidgetModel, lyricState: EchoWidgetLyricState, kinds: Set<EchoWidgetKind>,
                         now: Long, artworkRetryAt: Long?) {
        handler.removeCallbacks(tick)
        scheduledPausedRetry = null
        if (model.idle) {
            pausedRetryUsed = null
            return
        }
        if (!model.playing) {
            val key = ArtworkKey(model.mediaId, model.artworkUri ?: model.playUri)
            if (artworkRetryAt != null && pausedRetryUsed != key) {
                scheduledPausedRetry = key
                handler.postDelayed(tick, (artworkRetryAt - now).coerceAtLeast(250))
            }
            return
        }
        pausedRetryUsed = null
        val wait = model.nextWidgetRefresh(kinds, lyricState, now, artworkRetryAt) ?: return
        handler.postDelayed(tick, wait)
    }

    // ---- this phone ----

    private suspend fun local(): EchoWidgetModel {
        val live = surface ?: EchoPlaybackProcessRuntime.surfaceSnapshot
        if (live.hasTrack) {
            val (queue, position, total) = liveQueue()
            val (track, favorite) = track(live.mediaId)
            return EchoWidgetModel(
                idle = false,
                mediaId = live.mediaId,
                title = live.title.ifBlank { track?.title.orEmpty() },
                artist = live.artist,
                album = live.album,
                playing = live.isPlaying,
                positionMs = live.positionMs,
                durationMs = live.durationMs,
                observedAt = surfaceAt,
                playbackRate = surfaceRate,
                format = track?.let(::formatOf),
                rate = track?.sampleRateHz?.let(::rateOf),
                favorite = favorite,
                artworkUri = live.artworkUri,
                playUri = live.playUri,
                hasNext = live.hasNextTrack,
                hasPrevious = true,
                repeat = live.repeatMode != Player.REPEAT_MODE_OFF,
                queue = queue,
                queuePosition = position,
                queueTotal = total,
            )
        }
        val saved = try {
            LocalLibrary.get(context).playbackSessionStore.load()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            null
        }
        val current = saved?.queue?.getOrNull(saved.currentIndex) ?: return EchoWidgetModel()
        val (track, favorite) = track(current.id)
        val upcoming = saved.queue.drop(saved.currentIndex + 1).take(2).mapIndexed { i, ref ->
            ref.queueItem(-1, "${saved.currentIndex + 1 + i}")
        }
        return EchoWidgetModel(
            idle = false,
            mediaId = current.id,
            title = current.title,
            artist = current.artist,
            album = current.album,
            positionMs = saved.positionMs.coerceAtLeast(0),
            durationMs = current.durationMs,
            observedAt = SystemClock.elapsedRealtime(),
            format = track?.let(::formatOf),
            rate = (track?.sampleRateHz ?: current.sampleRateHz)?.let(::rateOf),
            favorite = favorite,
            artworkUri = current.artworkUri,
            playUri = current.uri,
            hasNext = saved.currentIndex + 1 < saved.queue.size,
            hasPrevious = true,
            queue = upcoming,
            queuePosition = saved.currentIndex + 1,
            queueTotal = saved.queue.size,
        )
    }

    /** The next two items in play order, read from the in-process player without a controller. */
    private fun liveQueue(): Triple<List<EchoWidgetQueueItem>, Int?, Int?> {
        val player = EchoPlaybackProcessRuntime.enginePolicyOrNull()?.boundPlayer()
            ?.takeIf { it.applicationLooper == Looper.myLooper() } ?: return Triple(emptyList(), null, null)
        val timeline = player.currentTimeline
        if (timeline.isEmpty) return Triple(emptyList(), null, null)
        val items = mutableListOf<EchoWidgetQueueItem>()
        var index = player.currentMediaItemIndex
        while (items.size < 2) {
            index = timeline.getNextWindowIndex(index, Player.REPEAT_MODE_OFF, player.shuffleModeEnabled)
            if (index == C.INDEX_UNSET) break
            val item = player.getMediaItemAt(index)
            items += item.toEchoTrackRef().queueItem(index, item.mediaId)
        }
        return Triple(items, player.currentMediaItemIndex + 1, player.mediaItemCount)
    }

    private fun EchoTrackRef.queueItem(index: Int, key: String) = EchoWidgetQueueItem(
        index = index, title = title, artist = artist, durationMs = durationMs,
        artworkUri = artworkUri, playUri = uri, key = key,
    )

    /** Library row and favorite state for a local track; other sources have neither. */
    private suspend fun track(id: String?): Pair<LibraryTrackEntity?, Boolean?> {
        if (id == null) return null to null
        row?.takeIf { it.first == id }?.let { return it.second to it.third }
        val collections = LocalLibrary.get(context).collections
        val entity = try {
            collections.widgetTrack(id)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            null
        }
        val favorite = entity?.let {
            try {
                collections.isFavoriteTrack(id)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                null
            }
        }
        row = Triple(id, entity, favorite)
        return entity to favorite
    }

    private suspend fun toggleFavorite() {
        val id = (surface?.takeIf { it.hasTrack } ?: EchoPlaybackProcessRuntime.surfaceSnapshot).mediaId
            ?: drawn?.model?.mediaId ?: return
        LocalLibrary.get(context).collections.toggleFavoriteTrack(id)
        row = null
    }

    private fun formatOf(track: LibraryTrackEntity): String? {
        val mime = (track.mimeType ?: runCatching { context.contentResolver.getType(android.net.Uri.parse(track.contentUri)) }
            .getOrNull())?.lowercase().orEmpty()
        val known = when {
            "flac" in mime -> "FLAC"
            "mpeg" in mime || "mp3" in mime -> "MP3"
            "wav" in mime -> "WAV"
            "aiff" in mime -> "AIFF"
            "ape" in mime -> "APE"
            "opus" in mime -> "OPUS"
            "ogg" in mime || "vorbis" in mime -> "OGG"
            "dsf" in mime || "dff" in mime || "dsd" in mime -> "DSD"
            "alac" in mime -> "ALAC"
            "mp4" in mime || "aac" in mime || "m4a" in mime -> "AAC"
            else -> null
        }
        return known ?: track.fileName?.substringAfterLast('.', "")?.uppercase()?.takeIf { it.length in 2..4 }
    }

    /** 44100 → "44.1 kHz", 22050 → "22.05 kHz", 96000 → "96 kHz". */
    private fun rateOf(hz: Int): String? = if (hz <= 0) null else
        java.math.BigDecimal(hz).movePointLeft(3).stripTrailingZeros().toPlainString() + " kHz"

    companion object {
        @Volatile
        private var instance: EchoWidgetRuntime? = null

        fun get(context: Context): EchoWidgetRuntime = instance ?: synchronized(this) {
            instance ?: EchoWidgetRuntime(context.applicationContext).also { instance = it }
        }

        /** Starts the runtime at process start only when a widget is placed. */
        fun startIfPlaced(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val placed = EchoWidgetKind.entries.any {
                manager.getAppWidgetIds(ComponentName(context, it.provider)).isNotEmpty()
            }
            if (placed) get(context).requestRender()
        }
    }
}
