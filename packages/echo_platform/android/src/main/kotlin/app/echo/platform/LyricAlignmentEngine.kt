package app.echo.platform

import android.content.Context
import android.os.SystemClock
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.playback.decodeLyricAudio
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import moe.ouom.neriplayer.core.player.lyrics.align.engine.LyricAlignNativeBridge as Native
import moe.ouom.neriplayer.core.player.lyrics.align.engine.LyricReading
import moe.ouom.neriplayer.core.player.lyrics.align.engine.PronunciationTable
import moe.ouom.neriplayer.core.player.lyrics.align.engine.likelierReading
import moe.ouom.neriplayer.lyrics.align.LyricAlignPlan
import moe.ouom.neriplayer.lyrics.align.LyricEntry
import moe.ouom.neriplayer.lyrics.align.planLyricAlignment
import org.pytorch.executorch.EValue
import org.pytorch.executorch.Module
import org.pytorch.executorch.Tensor
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import moe.ouom.neriplayer.lyrics.align.LyricAlignment

/** A single analysis at a time. No background playback changes or automatic writes. */
internal object LyricAlignmentEngine {
    private class Request(val background: Boolean) {
        @Volatile var cancelled = false
    }

    private val waiting = ConcurrentHashMap<String, Request>()
    private val lock = Mutex()
    private val cleanup = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var eviction: Job? = null
    private var cache: LyricTimingCache? = null
    private var lastAudio: String? = null
    private var lastSong = 0L

    private fun cache(context: Context) = cache ?: LyricTimingCache(context).also { cache = it }

    fun cancel(id: String) {
        waiting[id]?.cancelled = true
    }

    private fun releaseSong() {
        if (lastSong != 0L) Native.releaseSong(lastSong)
        lastSong = 0L
        lastAudio = null
    }

    /** The UI can try another lyric source without decoding the song again.
     * Only the most recent analysis is held, and only while exploring candidates. */
    private fun expireSoon() {
        eviction?.cancel()
        if (lastSong == 0L) return
        eviction = cleanup.launch {
            delay(45_000)
            lock.withLock { releaseSong() }
        }
    }

    suspend fun manage(context: Context, action: String, uri: android.net.Uri? = null) =
        withContext(Dispatchers.IO) {
            if (action == "remove" || action == "clear") waiting.values.forEach { it.cancelled = true }
            lock.withLock {
                when (action) {
                    "remove", "clear" -> {
                        releaseSong()
                        cache(context).clear()
                        if (action == "remove") LyricAlignmentModels.remove(context)
                    }
                    "download" -> LyricAlignmentModels.files(context, true) {}
                    "import" -> LyricAlignmentModels.install(context, requireNotNull(uri))
                    "status" -> Unit
                    else -> throw IllegalArgumentException()
                }
                mapOf("status" to LyricAlignmentModels.status(context), "cacheBytes" to cache(context).bytes())
            }
        }

    suspend fun generate(
        context: Context,
        row: LibraryTrackEntity,
        lines: List<Map<String, Any?>>,
        id: String,
        download: Boolean,
    ): List<Map<String, Any>> {
        val result = compare(context, row, listOf(lines), id, download, false).single()
        return result.timings().ifEmpty { throw LibraryFailure("alignmentMismatch", "No reliable word timings") }
    }

    internal class Match(val value: LyricAlignment?, val cached: Boolean) {
        fun timings(): List<Map<String, Any>> = value?.lines.orEmpty().filter { it.trusted }.map {
            mapOf("index" to it.entryIndex, "ends" to it.unitEnds,
                "startsMs" to it.startMs, "endsMs" to it.endMs)
        }

        fun toChannel() = mapOf(
            "lines" to timings(), "total" to (value?.lines?.size ?: 0),
            "offset" to value?.offsetMs, "cached" to cached,
            "positions" to value?.lines.orEmpty().filter { !it.trusted && it.startMs.first() >= 0 }
                .map { listOf(it.entryIndex, it.startMs.first()) },
        )
    }

    suspend fun compare(
        context: Context,
        row: LibraryTrackEntity,
        candidates: List<List<Map<String, Any?>>>,
        id: String,
        download: Boolean,
        background: Boolean,
    ) = withContext(Dispatchers.IO) {
        if (row.durationMs > 900_000 || "#cue:" in row.id || !LyricAlignmentModels.supported()) {
            throw LibraryFailure("alignmentUnsupported", "Unsupported audio or device")
        }
        require(id.isNotBlank() && candidates.size in 1..6)
        val request = Request(background)
        if (!background) waiting.values.filter { it.background }.forEach { it.cancelled = true }
        if (waiting.size >= 4 || waiting.putIfAbsent(id, request) != null) {
            throw LibraryFailure("alignmentBusy", "Already aligning")
        }
        val job = currentCoroutineContext()
        var deadline = Long.MAX_VALUE
        val checkActive = {
            job.ensureActive()
            if (request.cancelled || SystemClock.elapsedRealtime() > deadline) {
                throw LibraryFailure("alignmentStopped", "Alignment stopped")
            }
        }
        try {
            lock.withLock {
                checkActive()
                val cache = cache(context)
                val persistent = row.source != "incoming" || (row.sizeBytes > 0 && row.dateModifiedSeconds > 0)
                val audio = if (persistent) cache.audioKey(row) else "temporary-${SystemClock.elapsedRealtimeNanos()}"
                var installed: List<File>? = null
                var table: PronunciationTable? = null
                try {
                    candidates.map { lines ->
                        checkActive()
                        if (lines.size !in 2..1500) return@map Match(null, false)
                        val entries = lines.map { LyricEntry(it["text"] as String, (it["start"] as Number).toLong()) }
                        if (entries.any { it.text.length > 1024 } || entries.sumOf { it.text.length } > 30000) {
                            return@map Match(null, false)
                        }
                        val key = cache.key(audio, entries)
                        cache.read(key, entries)?.let { return@map Match(it, true) }
                        if (cache.unmatched(key)) return@map Match(null, true)
                        val assets = installed ?: try {
                            LyricAlignmentModels.files(context, download, checkActive).also {
                                installed = it
                                deadline = SystemClock.elapsedRealtime() + 90_000
                            }
                        } catch (_: IOException) {
                            throw LibraryFailure("alignmentDownload", "Could not install model")
                        }
                        checkActive()
                        if (!Native.available) throw LibraryFailure("alignmentUnsupported", "Native library unavailable")
                        val pronouncer = table ?: PronunciationTable.open(assets.last()).also { table = it }
                        val plan = planLyricAlignment(entries, pronouncer)
                        if (plan == null) {
                            cache.rememberMiss(key)
                            return@map Match(null, false)
                        }
                        if (lastAudio != audio) {
                            releaseSong()
                            lastSong = listen(context, row.contentUri, assets, checkActive)
                            lastAudio = audio
                        }
                        checkActive()
                        val best = likelierReading(read(lastSong, plan), plan.cantonese?.let { read(lastSong, it) })
                            ?.alignment?.takeIf { it.usable }
                        checkActive()
                        if (best == null) cache.rememberMiss(key) else if (persistent) cache.write(key, best)
                        Match(best, false)
                    }
                } finally {
                    table?.close()
                    expireSoon()
                }
            }
        } catch (_: LinkageError) {
            throw LibraryFailure("alignmentUnsupported", "Unavailable runtime")
        } finally {
            waiting.remove(id)
        }
    }

    private fun listen(context: Context, uri: String, files: List<File>, checkActive: () -> Unit): Long {
        var song = 0L
        var ready = false
        try {
            decodeLyricAudio(context, uri, checkActive, { rate ->
                song = Native.createSong(rate)
                check(song != 0L)
            }) { samples, count -> check(Native.pushAudio(song, samples, count)) }
            check(Native.finishAudio(song, 2) > 0)
            files.take(2).forEachIndexed { index, file -> infer(song, index, file, checkActive) }
            ready = true
            return song
        } finally {
            if (!ready && song != 0L) Native.releaseSong(song)
        }
    }

    private fun buffer(count: Int) = ByteBuffer.allocateDirect(count * 4)
        .order(ByteOrder.nativeOrder()).asFloatBuffer()

    private fun infer(song: Long, listener: Int, file: File, checkActive: () -> Unit) {
        checkActive()
        Module.load(file.absolutePath, Module.LOAD_MODE_MMAP, 1).use { module ->
            val input = buffer(80 * 2000)
            val value = EValue.from(Tensor.fromBlob(input, longArrayOf(1, 80, 2000)))
            while (true) {
                checkActive()
                val window = Native.nextWindow(song, listener)
                if (window == Native.HEARD_EVERYTHING) break
                check(window >= 0 && Native.readWindow(song, window, input))
                val scores = module.forward(value).first().toTensor()
                check(scores.numel() == 1000L * 128)
                val output = (scores.getRawDataBuffer() as? FloatBuffer)?.takeIf { it.isDirect }
                    ?: buffer(1000 * 128).also { scores.copyDataInto(it) }
                check(Native.storeScores(song, listener, window, output, 127, true))
            }
        }
    }

    private fun read(song: Long, plan: LyricAlignPlan): LyricReading? {
        val times = IntArray(plan.unitEnds.size * 2)
        val confidence = FloatArray(plan.lineEnds.size)
        val trusted = BooleanArray(confidence.size)
        val offset = Native.align(song, plan.symbols, plan.unitEnds, plan.lineEnds,
            plan.asides, plan.lineStartMs, times, confidence, trusted)
        if (offset == Native.FAILED) return null
        return LyricReading(plan.toAlignment(times, trusted, offset.takeIf { it != Native.NO_OFFSET }), confidence)
    }
}
