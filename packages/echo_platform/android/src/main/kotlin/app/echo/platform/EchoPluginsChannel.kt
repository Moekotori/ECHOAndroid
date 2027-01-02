package app.echo.platform

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import app.echo.android.plugin.*
import app.echo.android.playback.EchoPluginPlayback
import app.echo.android.playback.EchoLibraryQueuePage
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.ByteArrayOutputStream
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume
import org.json.JSONObject

/** One owner per Flutter engine. Scripts, IO and timers run in the upstream sandbox. */
@UnstableApi
internal class EchoPluginsChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    private val library: LocalLibrary,
    private val playback: EchoPlaybackChannel,
    private val activity: () -> Activity?,
) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private val root = File(context.filesDir, "mobile-plugins")
    private val now = AtomicReference(PlaybackSnapshot())
    private val methods = MethodChannel(messenger, "app.echo.platform/plugins")
    private val events = EventChannel(messenger, "app.echo.platform/plugins/state")
    private var sink: EventChannel.EventSink? = null
    private var engine: PluginEngine? = null
    @Volatile private var closed = false
    private val pendingSnapshot = AtomicReference<Map<String, Any?>?>(null)
    private val deliveryScheduled = AtomicBoolean(false)
    private val deliver = Runnable {
        deliveryScheduled.set(false)
        val payload = pendingSnapshot.getAndSet(null)
        if (!closed && payload != null) sink?.success(payload)
    }
    private var pending: MethodChannel.Result? = null
    private var exportBytes: ByteArray? = null
    private val mobileCache = mutableMapOf<String, String?>()
    private val unbindPlayback = EchoPluginPlayback.bind(::resolveQueuedSource)
    private val services = object : PluginServices {
        override fun playbackSnapshot() = now.get()
        override fun transport(command: TransportCommand) {
            val type = when (command) {
                TransportCommand.Play -> "play"
                TransportCommand.Pause -> "pause"
                TransportCommand.Next -> "next"
                TransportCommand.Previous -> "previous"
                is TransportCommand.Seek -> "seek"
            }
            main.post {
                if (!closed) methods.invokeMethod("transport", mapOf(
                    "command" to type,
                    "positionMs" to (command as? TransportCommand.Seek)?.positionMs,
                ))
            }
        }
        override fun searchLibrary(query: String): List<LibraryTrackHit> = runBlocking(Dispatchers.IO) {
            val page = library.tracks(query.take(256), 0, 20, null)
            (page["tracks"] as? List<*>)?.mapNotNull { raw ->
                val row = raw as? Map<*, *> ?: return@mapNotNull null
                LibraryTrackHit(row["id"] as? String ?: "", row["title"] as? String ?: "",
                    row["artist"] as? String ?: "", row["album"] as? String ?: "")
            }.orEmpty()
        }
        override fun fetch(url: String) = PluginHttp.fetch(url, ::openMobilePluginHttp)
    }

    init {
        methods.setMethodCallHandler(::onCall)
        events.setStreamHandler(this)
    }

    private fun runtime(): PluginEngine = engine ?: PluginEngine(root, services).also { value ->
        engine = value
        value.addListener { snapshot -> publish(snapshot) }
        value.start()
    }

    private fun publish(snapshot: PluginsSnapshot) {
        // Called on the sandbox worker. Cache only the immutable manifest, never script storage.
        val payload = snapshot.wire { id ->
            synchronized(mobileCache) {
                if (!mobileCache.containsKey(id)) mobileCache[id] = runCatching {
                    JSONObject(File(root, "$id/echo-plugin.json").readText()).optJSONObject("mobile")?.toString()
                }.getOrNull()
                mobileCache[id]
            }
        }
        if (closed) return
        pendingSnapshot.set(payload)
        if (deliveryScheduled.compareAndSet(false, true)) main.postDelayed(deliver, 32)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        val value = runtime()
        scope.launch(Dispatchers.IO) { publish(value.snapshot) }
    }
    override fun onCancel(arguments: Any?) { sink = null }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            if (call.method == "stop") { stop(); result.success(null); return }
            val runtime = runtime()
            when (call.method) {
                "start" -> result.success(runtime.snapshot.wire { null })
                "enable" -> { runtime.setEnabled(call.id(), call.argument<Boolean>("enabled") == true); result.success(null) }
                "grant" -> {
                    val permission = requireNotNull(PluginCapability.fromWire(call.text("permission")))
                    runtime.setGrant(call.id(), permission, call.argument<Boolean>("granted") == true)
                    result.success(null)
                }
                "preferences" -> {
                    val values = requireNotNull(call.argument<Map<String, Any?>>("values"))
                    require(values.size <= 48 && values.all { (k, v) ->
                        k.length <= 80 && (v is Boolean || v is Number || v is String && v.length <= 1000)
                    })
                    runtime.setPreferences(call.id(), values)
                    result.success(null)
                }
                "delete" -> { runtime.delete(call.id()); synchronized(mobileCache) { mobileCache.remove(call.id()) }; result.success(null) }
                "open" -> { runtime.openPage(call.id()); result.success(null) }
                "action" -> { runtime.performAction(call.id(), call.text("action")); result.success(null) }
                "searchSource", "browseSource" -> sourceRequest(result) {
                    val id = call.id()
                    val page = requireNotNull(call.argument<Int>("page"))
                    val found = sourceResult<PluginSourcePage> { done ->
                        if (call.method == "browseSource") {
                            runtime.browseSource(id, call.argument<String>("collectionId"), page, done)
                        } else {
                            runtime.searchSource(id, call.text("query"), page, done)
                        }
                    }
                    require(runtime.hasSource(id))
                    mapOf(
                        "tracks" to found.tracks.map { track -> mapOf(
                            "id" to track.id, "title" to track.title, "artist" to track.artist,
                            "album" to track.album, "durationMs" to track.durationMs,
                        ) },
                        "collections" to found.collections.map { group -> mapOf(
                            "id" to group.id, "title" to group.title, "kind" to group.kind, "subtitle" to group.subtitle,
                        ) },
                        "hasMore" to (found.hasMore && page < PluginSourcePage.MaxPage),
                        "truncated" to (found.hasMore && page >= PluginSourcePage.MaxPage),
                    )
                }
                "sourceLrc", "sourceArtwork" -> sourceRequest(result) {
                    val trackId = call.text("trackId")
                    val active = playback.activePluginSource(trackId) ?: return@sourceRequest null
                    if (!runtime.hasSource(active.pluginId)) return@sourceRequest null
                    if (call.method == "sourceLrc") return@sourceRequest active.lrc
                    val url = active.artworkUrl ?: return@sourceRequest null
                    val artwork = readPluginSourceArtwork(url)
                    artwork.takeIf { playback.activePluginSource(trackId) == active && runtime.hasSource(active.pluginId) }
                }
                "playSource" -> sourceRequest(result) {
                    val id = call.id()
                    val track = requireNotNull(call.arguments<Map<String, Any?>>()).toPluginTrack()
                    val rows = call.argument<List<Map<String, Any?>>>("tracks")?.also {
                        require(it.size in 1..PluginSourcePage.Size)
                    }?.map { it.toPluginTrack() } ?: listOf(track)
                    val index = call.argument<Int>("index") ?: 0
                    require(rows.getOrNull(index)?.id == track.id)
                    val cursor = call.argument<Map<String, Any?>>("continuation")
                    val next = cursor?.get("page") as? Int
                    val loader = if (next == null || next !in 2..PluginSourcePage.MaxPage) null else suspend {
                        pluginQueuePage(runtime, id, next, cursor["query"] as? String, cursor["collectionId"] as? String)
                    }
                    playback.playPluginSource(id, rows, index, loader) {
                        resolvePluginStream(runtime, id, track.id)
                    }
                }
                "submitSourceQueue" -> sourceRequest(result) {
                    val id = call.id()
                    val mode = when (call.argument<String>("mode")) {
                        "replace" -> PluginSourceQueueMode.Replace
                        "next" -> PluginSourceQueueMode.Next
                        "append" -> PluginSourceQueueMode.Append
                        else -> throw IllegalArgumentException("Unknown plugin queue action")
                    }
                    val rows = requireNotNull(call.argument<List<Map<String, Any?>>>("tracks"))
                    require(rows.size in 1..PluginSourcePage.Size)
                    require(mode != PluginSourceQueueMode.Next || rows.size == 1)
                    playback.submitPluginQueue(id, rows.map { it.toPluginTrack() }, mode) {
                        engine === runtime && runtime.hasSource(id)
                    }
                }
                "playback" -> {
                    val snapshot = PlaybackSnapshot(
                        call.argument<String>("title").orEmpty().take(200),
                        call.argument<String>("artist").orEmpty().take(200),
                        call.argument<String>("album").orEmpty().take(200),
                        call.argument<Boolean>("playing") == true,
                        (call.argument<Number>("positionMs")?.toLong() ?: 0).coerceIn(0, 86_400_000),
                        (call.argument<Number>("durationMs")?.toLong() ?: 0).coerceIn(0, 86_400_000),
                    )
                    now.set(snapshot)
                    runtime.dispatchPlayback(snapshot)
                    result.success(null)
                }
                "install" -> install(requireNotNull(call.argument<ByteArray>("bytes")), result)
                "previewPackageLink" -> sourceRequest(result, "pluginLinkDownload") {
                    withContext(Dispatchers.IO) {
                        val download = downloadPluginPackage(requireNotNull(call.argument<String>("url")))
                        val cache = File(context.cacheDir, "plugin-package-preview")
                        val manifest = requireNotNull(inspectPluginPackage(cache, download.bytes))
                        mapOf(
                            "bytes" to download.bytes,
                            "host" to download.host,
                            "id" to manifest.id,
                            "name" to manifest.name,
                            "version" to manifest.version,
                            "requested" to manifest.permissions.map { it.wire },
                        )
                    }
                }
                "installLinkedPackage" -> install(
                    requireNotNull(call.argument<ByteArray>("bytes")), result, onlyNew = true,
                )
                "import" -> picker(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE); type = "*/*"
                }, IMPORT, result)
                "export" -> {
                    val id = call.id()
                    require(runtime.snapshot.plugins.any { it.id == id })
                    if (pending != null) { result.error("pluginBusy", "A file picker is already open", null); return }
                    scope.launch {
                        try {
                            val bytes = withContext(Dispatchers.IO) { packageBytes(id) }
                            exportBytes = bytes
                            picker(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE); type = "application/zip"
                                putExtra(Intent.EXTRA_TITLE, "$id.zip")
                            }, EXPORT, result)
                        } catch (_: Exception) { result.error("pluginExport", "Could not export plugin", null) }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) { result.error("pluginRequest", "Could not complete the plugin request", null) }
    }

    private fun sourceRequest(
        result: MethodChannel.Result,
        errorCode: String = "pluginSourceUnavailable",
        work: suspend () -> Any?,
    ) {
        scope.launch {
            try {
                val value = work()
                result.success(if (value === Unit) null else value)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                result.error(errorCode, "Could not complete the plugin request", null)
            }
        }
    }

    private suspend fun <T : Any> sourceResult(start: ((T?) -> Unit) -> Future<*>): T =
        requireNotNull(withTimeoutOrNull(3_500) {
            suspendCancellableCoroutine { continuation ->
                val task = start { continuation.resume(it) }
                continuation.invokeOnCancellation { task.cancel(false) }
            }
        })

    suspend fun searchLyrics(request: PluginLyricsRequest): List<PluginLyricsCandidate> =
        withContext(Dispatchers.Main.immediate) {
            val owner = runtime()
            withTimeoutOrNull(8_000) {
                suspendCancellableCoroutine { continuation ->
                    val task = owner.searchLyrics(request) { continuation.resume(it) }
                    continuation.invokeOnCancellation { task.cancel(false) }
                }
            }.orEmpty().takeIf { engine === owner }.orEmpty()
        }

    private suspend fun pluginQueuePage(
        owner: PluginEngine, id: String, first: Int, query: String?, collectionId: String?,
    ): EchoLibraryQueuePage {
        var page = first
        while (page <= PluginSourcePage.MaxPage) {
            check(!closed && engine === owner && owner.hasSource(id))
            val found = sourceResult<PluginSourcePage> { done ->
                if (query.isNullOrEmpty()) owner.browseSource(id, collectionId, page, done)
                else owner.searchSource(id, query, page, done)
            }
            check(!closed && engine === owner && owner.hasSource(id))
            val more = found.hasMore && page < PluginSourcePage.MaxPage
            if (found.tracks.isNotEmpty() || !more) {
                val next = page + 1
                return EchoLibraryQueuePage(
                    emptyList(), if (!more) null else suspend { pluginQueuePage(owner, id, next, query, collectionId) },
                    mediaItems = found.tracks.map { it.toQueueItem(id) },
                )
            }
            page++
        }
        return EchoLibraryQueuePage(emptyList(), null)
    }

    private suspend fun resolvePluginStream(owner: PluginEngine, pluginId: String, trackId: String): PluginSourceStream {
        val stream = sourceResult<PluginSourceStream> { owner.resolveSource(pluginId, trackId, it) }
        require(engine === owner && owner.hasSource(pluginId))
        return stream
    }

    private suspend fun resolveQueuedSource(item: MediaItem): MediaItem? = withContext(Dispatchers.Main.immediate) {
        if (closed) return@withContext null
        val handle = PluginSourceHandle.from(item) ?: return@withContext null
        val stream = resolvePluginStream(runtime(), handle.pluginId, handle.trackId)
        item.withPluginStream(handle.pluginId, stream)
    }

    private fun install(bytes: ByteArray, result: MethodChannel.Result, onlyNew: Boolean = false) {
        val owner = runtime()
        val onInstalled: (PluginInstallResult) -> Unit = installed@ { installed ->
            if (closed || engine !== owner) {
                main.post { result.error("pluginStopped", "Plugin runtime stopped", null) }
                return@installed
            }
            synchronized(mobileCache) { mobileCache.clear() }
            publish(owner.snapshot)
            main.post {
                if (closed) return@post
                when (installed) {
                    is PluginInstallResult.Installed -> result.success(installed.id)
                    is PluginInstallResult.Rejected -> result.error("pluginPackage", installed.reason.name, null)
                }
            }
        }
        if (onlyNew) owner.installNew(bytes, onInstalled) else owner.install(bytes, onInstalled)
    }

    private fun picker(intent: Intent, request: Int, result: MethodChannel.Result) {
        if (pending != null) { result.error("pluginBusy", "A file picker is already open", null); return }
        val host = activity() ?: run { exportBytes = null; result.error("activityUnavailable", "No activity", null); return }
        pending = result
        try { host.startActivityForResult(intent, request) }
        catch (_: Exception) { pending = null; exportBytes = null; result.error("pluginPicker", "Could not open files", null) }
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != IMPORT && request != EXPORT) return false
        val result = pending ?: return true
        pending = null
        val bytes = exportBytes
        exportBytes = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) { result.success(if (request == EXPORT) false else null); return true }
        scope.launch {
            try {
                if (request == IMPORT) {
                    val input = withContext(Dispatchers.IO) {
                        context.contentResolver.openInputStream(uri)?.use { it.readBytesBounded(PluginLimits.MaxZipBytes) }
                            ?: error("unreadable")
                    }
                    install(input, result)
                } else {
                    withContext(Dispatchers.IO) {
                        context.contentResolver.openOutputStream(uri, "wt")?.use { it.write(requireNotNull(bytes)) }
                            ?: error("unwritable")
                    }
                    result.success(true)
                }
            } catch (_: Exception) { result.error("pluginFile", "Could not read or write plugin package", null) }
        }
        return true
    }

    private fun packageBytes(id: String): ByteArray {
        val folder = File(root, id)
        val output = ByteArrayOutputStream()
        var total = 0
        var count = 0
        ZipOutputStream(output).use { zip ->
            folder.walkTopDown().filter { it.isFile }.forEach { file ->
                val name = file.relativeTo(folder).invariantSeparatorsPath
                if (name == "storage.json" || name.startsWith(".")) return@forEach
                require(++count <= PluginLimits.MaxEntries)
                val bytes = file.readBytes()
                total += bytes.size
                require(bytes.size <= PluginLimits.MaxEntryBytes && total <= PluginLimits.MaxTotalBytes)
                zip.putNextEntry(ZipEntry(name)); zip.write(bytes); zip.closeEntry()
            }
        }
        return output.toByteArray().also { require(it.size <= PluginLimits.MaxZipBytes) }
    }

    fun detachActivity() {
        pending?.error("activityUnavailable", "File picker closed", null)
        pending = null; exportBytes = null
    }
    private fun stop() {
        engine?.close(); engine = null; now.set(PlaybackSnapshot())
        synchronized(mobileCache) { mobileCache.clear() }
    }
    fun close() {
        closed = true; unbindPlayback(); detachActivity(); stop()
        main.removeCallbacks(deliver); pendingSnapshot.set(null)
        methods.setMethodCallHandler(null); events.setStreamHandler(null); sink = null
    }
    private fun MethodCall.id() = text("id").also { require(Regex("^[a-z0-9_.-]{1,80}$").matches(it)) }
    companion object { const val IMPORT = 8030; const val EXPORT = 8031 }
}

private fun Map<String, Any?>.toPluginTrack(): PluginSourceTrack {
    val id = (get("trackId") as? String)?.also { require(PluginSourceTrack.isValidId(it)) }
    val title = (get("title") as? String)?.trim()?.take(200)
    require(id != null && !title.isNullOrEmpty())
    return PluginSourceTrack(
        id, title, (get("artist") as? String).orEmpty().trim().take(200),
        (get("album") as? String).orEmpty().trim().take(200),
        ((get("durationMs") as? Number)?.toLong() ?: 0).coerceIn(0, 86_400_000),
    )
}

private fun PluginsSnapshot.wire(mobile: (String) -> String?) = mapOf(
    "loaded" to loaded,
    "plugins" to plugins.map { p -> mapOf(
        "id" to p.id, "name" to p.name, "version" to p.version, "summary" to p.summary,
        "enabled" to p.enabled, "requested" to p.requested.map { it.wire },
        "grants" to p.grants.map { it.wire }, "error" to p.errorCode,
        "logs" to p.logs, "mobile" to mobile(p.id),
        "page" to p.page?.let { page -> mapOf("title" to page.title, "items" to page.items.map { item ->
            when (item) {
                is PluginPageItem.Text -> mapOf("type" to "text", "text" to item.text)
                is PluginPageItem.Button -> mapOf("type" to "button", "id" to item.id, "label" to item.label)
                is PluginPageItem.Rows -> mapOf("type" to "list", "rows" to item.rows.map { mapOf("title" to it.title, "subtitle" to it.subtitle) })
            }
        }) },
    ) },
)
