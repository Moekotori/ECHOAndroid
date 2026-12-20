package app.echo.platform

import android.content.Context
import android.util.Log
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.library.LibrarySource
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.asQueueEntry
import app.echo.android.playback.queueContext
import app.echo.android.playback.toEchoTrackRef
import app.echo.android.playback.toMediaItem
import app.echo.android.playback.withQueueContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

internal const val SmartRadioAlbum = "album-playback"
private const val radioPrefix = "smart-radio/"

internal fun MediaItem.smartRadioReasons(): List<String> {
    val context = queueContext() ?: return emptyList()
    if (context.nextUp) return emptyList()
    val source = context.source ?: return emptyList()
    return if (source.startsWith(radioPrefix)) source.substringAfterLast('/').split(',') else emptyList()
}

@UnstableApi
internal class LocalSmartRadio(context: Context, private val library: LocalLibrary, private val catalog: SmartRadioCatalog) {
    private val runtime = EchoPlaybackProcessRuntime
    private val prefs = context.getSharedPreferences("echo_local_smart_radio", Context.MODE_PRIVATE)
    val changes = MutableStateFlow(0L)
    var enabled = prefs.getBoolean("enabled", false)
        private set
    var rules = SmartRadioRules().let { defaults ->
        SmartRadioRules(
            SmartRadioStrategy.entries.firstOrNull { it.name == prefs.getString("strategy", null) } ?: defaults.strategy,
            defaults.intervals.mapIndexed { i, rule ->
                RadioInterval(prefs.getBoolean("interval$i", rule.enabled), prefs.getInt("window$i", rule.window).coerceIn(1, 100))
            },
            prefs.getBoolean("strict", false),
        )
    }
        private set
    var loading = false
        private set

    private var bound: Player? = null
    private var started = false
    private var schedule: Job? = null
    private var refill: Job? = null
    private var retry: Job? = null
    private var requested: String? = null
    private var suppressed: String? = null
    private var advance: String? = null
    private val rejected = linkedSetOf<String>()
    private val listener = object : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) {
            if (events.containsAny(Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_TIMELINE_CHANGED,
                    Player.EVENT_REPEAT_MODE_CHANGED, Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED,
                    Player.EVENT_PLAYBACK_STATE_CHANGED, Player.EVENT_PLAY_WHEN_READY_CHANGED, Player.EVENT_PLAYER_ERROR)) {
                refresh()
            }
        }
    }

    fun start() {
        if (started) return
        started = true
        runtime.scope.launch { runtime.surface.collect { bind() } }
        runtime.scope.launch { runtime.abLoop.collect { refresh() } }
        runtime.scope.launch { runtime.queuePaging.collect { refresh() } }
    }

    fun setEnabled(value: Boolean) {
        if (enabled == value) return
        enabled = value
        prefs.edit().putBoolean("enabled", value).apply()
        suppressed = null
        resetRefill()
        changed()
        refresh()
    }

    fun rulesWire(): Map<String, Any> = mapOf(
        "strategy" to rules.strategy.name, "strict" to rules.strict,
        "intervals" to rules.intervals.map { mapOf("enabled" to it.enabled, "window" to it.window) },
    )

    fun updateRules(values: Map<String, Any?>) {
        val strategy = SmartRadioStrategy.valueOf(requireNotNull(values["strategy"] as? String))
        val windows = (values["intervals"] as? List<*>)?.map {
            val rule = it as Map<*, *>
            RadioInterval(rule["enabled"] == true, (rule["window"] as Number).toInt().coerceIn(1, 100))
        } ?: rules.intervals
        require(windows.size == 3)
        val next = SmartRadioRules(strategy, windows, values["strict"] as? Boolean ?: rules.strict)
        if (next == rules) return
        rules = next
        prefs.edit().putString("strategy", next.strategy.name).putBoolean("strict", next.strict).apply {
            next.intervals.forEachIndexed { i, rule -> putBoolean("interval$i", rule.enabled).putInt("window$i", rule.window) }
        }.apply()
        resetRefill()
        bound?.let { player ->
            for (index in player.mediaItemCount - 1 downTo player.currentMediaItemIndex + 1) {
                if (player.getMediaItemAt(index).smartRadioReasons().isNotEmpty()) player.removeMediaItem(index)
            }
        }
        changed()
        refresh()
    }

    fun feedback(index: Int, entryId: String, keep: Boolean) {
        val player = bound ?: throw staleQueue()
        if (index != player.currentMediaItemIndex + 1 || index !in 0 until player.mediaItemCount) throw staleQueue()
        val item = player.getMediaItemAt(index)
        if (item.smartRadioReasons().isEmpty() || item.queueContext()?.entryId != entryId) throw staleQueue()
        if (keep) {
            val context = requireNotNull(item.queueContext())
            player.replaceMediaItem(index, item.withQueueContext(context.copy(
                nextUp = true, source = SmartRadioAlbum.takeIf { item.albumRadio() },
            )))
        } else {
            rejected += item.mediaId
            if (rejected.size > 100) rejected.remove(rejected.first())
            resetRefill()
            player.removeMediaItem(index)
            refresh()
        }
    }

    fun newQueue() {
        rejected.clear()
        suppressed = null
        resetRefill()
    }

    fun clearUpcoming() {
        suppressed = bound?.currentMediaItem?.key()
        resetRefill()
    }

    fun advanceAtTail(): Boolean {
        val player = bound ?: return false
        val current = player.currentMediaItem ?: return false
        if (!eligible(player, current) || player.hasNextMediaItem()) return false
        advance = current.key()
        retry?.cancel()
        retry = null
        refresh()
        return true
    }

    fun canAdvance(): Boolean = bound?.let { player ->
        player.currentMediaItem?.let { eligible(player, it) } == true
    } == true

    private fun staleQueue() = LibraryFailure("queueChanged", "The playback queue has changed")

    private fun bind() {
        val player = runtime.enginePolicyOrNull()?.boundPlayer()
        if (player === bound) return
        bound?.removeListener(listener)
        bound = player
        resetRefill()
        player?.addListener(listener)
        refresh()
    }

    private fun refresh() {
        if (schedule?.isActive == true) return
        schedule = runtime.scope.launch {
            // Avoid changing the queue from inside a Media3 listener callback.
            kotlinx.coroutines.yield()
            refillIfNeeded()
        }
    }

    private fun refillIfNeeded() {
        val player = bound ?: return
        val current = player.currentMediaItem
        if (current == null || !eligible(player, current)) {
            resetRefill()
            return
        }
        val key = current.key()
        if (requested != key) {
            val shouldAdvance = advance == key
            resetRefill()
            requested = key
            if (shouldAdvance) advance = key
        }
        val waiting = waiting(player, current)
        if (waiting.size > 2 || refill?.isActive == true || retry?.isActive == true) return
        val seed = current.identity()
        val history = (waiting.asReversed().asSequence() + sequenceOf(current) +
            (player.currentMediaItemIndex - 1 downTo maxOf(0, player.currentMediaItemIndex - 100)).asSequence()
                .map(player::getMediaItemAt)).take(100).map { it.identity() }.toList()
        val selectedRules = rules
        val excluded = waiting.mapTo(rejected.toMutableSet()) { it.mediaId }
        refill = runtime.scope.launch {
            setLoading(true)
            try {
                val picks = catalog.pick(seed, current.albumRadio(), excluded, history, 5 - waiting.size, selectedRules)
                val tracks = library.playbackTracks(picks.map { it.identity.id }).associateBy { it.id }
                if (bound !== player || player.currentMediaItem?.key() != key || !eligible(player, current) || rules != selectedRules) return@launch
                val latest = waiting(player, current)
                val queued = latest.mapTo(mutableSetOf()) { it.mediaId }
                val additions = picks.asSequence().filter { it.identity.id !in queued && it.identity.id !in rejected }
                    .mapNotNull { pick -> tracks[pick.identity.id]?.let { it to pick.reasons } }
                    .take((5 - latest.size).coerceAtLeast(0)).toList()
                if (additions.isNotEmpty()) {
                    runtime.enginePolicyOrNull()?.let { engine -> additions.forEach { engine.mergeQueueLookups(it.first) } }
                    val exhausted = player.playbackState == Player.STATE_ENDED && player.playWhenReady
                    val at = if (current.albumRadio()) player.currentMediaItemIndex + 1 + latest.size else player.mediaItemCount
                    player.addMediaItems(at, additions.map { (track, reasons) ->
                        val scope = if (current.albumRadio()) "album/" else ""
                        track.toMediaItem().asQueueEntry(source = radioPrefix + scope + reasons.joinToString(","))
                    })
                    if ((advance == key || exhausted) && player.hasNextMediaItem()) {
                        player.seekToNextMediaItem()
                        player.prepare()
                    }
                    trimHistory(player)
                } else if (!rules.strict && player.currentMediaItemIndex > 0 && player.playWhenReady &&
                    player.playbackState == Player.STATE_ENDED) {
                    player.seekToDefaultPosition()
                    player.prepare()
                }
                advance = null
                if (latest.size + additions.size < 5) retry(60_000)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w("EchoSmartRadio", "Candidate query failed", error)
                retry(3_000)
            } finally {
                if (isActive) setLoading(false)
            }
        }
    }

    private fun retry(ms: Long) {
        retry = runtime.scope.launch {
            delay(ms)
            retry = null
            refresh()
        }
    }

    private fun eligible(player: Player, current: MediaItem): Boolean {
        if (!enabled || player.repeatMode != Player.REPEAT_MODE_OFF || player.shuffleModeEnabled ||
            current.key() == suppressed || player.playerError != null || runtime.abLoop.value.active) return false
        if (runtime.enginePolicyOrNull()?.hasPendingLibraryQueuePage() == true) return false
        return current.toEchoTrackRef(0L).sourceId in setOf(LibrarySource.MediaStore.id, LibrarySource.Saf.id)
    }

    private fun waiting(player: Player, current: MediaItem): List<MediaItem> {
        val start = player.currentMediaItemIndex + 1
        return (start until minOf(player.mediaItemCount, start + 6)).asSequence().map(player::getMediaItemAt)
            .takeWhile { !current.albumRadio() || it.queueContext()?.nextUp == true || it.identity().album == current.identity().album }
            .toList()
    }

    private fun trimHistory(player: Player) {
        val cutoff = player.currentMediaItemIndex - 101
        if (cutoff <= 0) return
        var removed = false
        for (index in cutoff - 1 downTo 0) {
            if (player.getMediaItemAt(index).smartRadioReasons().isNotEmpty()) {
                player.removeMediaItem(index)
                removed = true
            }
        }
        if (removed) {
            runtime.enginePolicyOrNull()?.retainQueueLookups(
                (0 until player.mediaItemCount).mapTo(HashSet()) { player.getMediaItemAt(it).mediaId },
            )
        }
    }

    private fun MediaItem.key() = queueContext()?.entryId ?: mediaId
    private fun MediaItem.identity() = RadioIdentity.from(mediaId, mediaMetadata.artist?.toString(),
        mediaMetadata.albumTitle?.toString(), mediaMetadata.albumArtist?.toString())
    private fun MediaItem.albumRadio() = queueContext()?.source.let { it == SmartRadioAlbum || it?.startsWith("${radioPrefix}album/") == true }

    private fun resetRefill() {
        refill?.cancel()
        refill = null
        retry?.cancel()
        retry = null
        requested = null
        advance = null
        setLoading(false)
    }

    private fun setLoading(value: Boolean) {
        if (loading == value) return
        loading = value
        changed()
    }

    private fun changed() { changes.value++ }
}
