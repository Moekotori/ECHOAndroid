package app.echo.platform

import android.app.Activity
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.nfc.NfcAdapter
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import app.echo.android.feature.library.NfcMusicChoice
import app.echo.android.feature.library.NfcMusicPhase
import app.echo.android.feature.library.NfcMusicUiState
import app.echo.android.nfc.NfcMusicController
import app.echo.android.nfc.NfcMusicTag
import app.echo.android.playback.EchoPlaybackLibraryIds
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

internal class EchoNfcMusicChannel(
    context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    private val library: LocalLibrary,
    private val playback: EchoPlaybackChannel,
) : Application.ActivityLifecycleCallbacks, EventChannel.StreamHandler, AutoCloseable {
    private val app = context.applicationContext as Application
    private val adapter = NfcAdapter.getDefaultAdapter(app)
    private val controller = NfcMusicController(app, scope)
    private val methods = MethodChannel(messenger, "app.echo.platform/nfc-music")
    private val events = EventChannel(messenger, "app.echo.platform/nfc-music/state")
    private var activity: Activity? = null
    private var resumed = false
    private var reader = false
    private var sink: EventChannel.EventSink? = null

    init {
        app.registerActivityLifecycleCallbacks(this)
        events.setStreamHandler(this)
        methods.setMethodCallHandler { method, result ->
            when (method.method) {
                "supported" -> return@setMethodCallHandler result.success(controller.supported)
                "prepare" -> {
                    val id = method.argument<String>("id").orEmpty()
                    val mediaId = when (method.argument<String>("kind")) {
                        "album" -> EchoPlaybackLibraryIds.album(id)
                        "playlist" -> EchoPlaybackLibraryIds.playlist(id)
                        else -> null
                    }
                    if (mediaId == null || id.isBlank() || mediaId.length > 2048 || !controller.supported) {
                        result.error("nfcUnavailable", "NFC is unavailable for this collection", null)
                        return@setMethodCallHandler
                    }
                    controller.prepare(mediaId, method.argument<String>("label").orEmpty())
                }
                "dismiss" -> controller.dismiss()
                "retry" -> controller.retry()
                "approve" -> controller.approveOverwrite()
                "choose" -> controller.chooseBinding()
                "query" -> controller.query(method.argument<String>("query").orEmpty())
                "bind" -> {
                    val id = method.argument<String>("id").orEmpty()
                    val choice = controller.state.value?.choices?.firstOrNull { it.mediaId == id }
                    if (choice == null) {
                        result.error("nfcSelectionChanged", "Select a catalog item again", null)
                        return@setMethodCallHandler
                    }
                    controller.bind(choice)
                }
                "play" -> controller.playBound()
                "settings" -> settings()
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
        scope.launch {
            controller.state.collect {
                updateReader()
                sink?.success(it?.wire())
            }
        }
        scope.launch {
            controller.play.collect { mediaId ->
                if (mediaId == null) return@collect
                try {
                    val ids = library.playbackCatalog.playableQueue(mediaId).map { it.mediaId }
                    val rows = library.queueTracks(ids).filter { it.source.isLocalAudioFile }
                    if (rows.isEmpty()) throw LibraryFailure("trackMissing", "The NFC library item is unavailable")
                    playback.playOpenedFiles(rows, collection = true)
                    controller.consumePlay()
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    controller.consumePlay()
                    Toast.makeText(app, R.string.echo_open_audio_failed, Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    fun open(intent: Intent?): Boolean {
        val token = intent?.let(NfcMusicTag::request) ?: return false
        controller.open(token)
        return true
    }

    fun attach(next: Activity) {
        if (activity === next) return
        detach()
        activity = next
        resumed = next.hasWindowFocus()
        updateReader()
    }

    fun detach() {
        disableReader()
        activity = null
        resumed = false
    }

    private fun settings() {
        val current = activity ?: return
        val action = if (controller.state.value?.phase == NfcMusicPhase.LaunchBlocked && Build.VERSION.SDK_INT >= 36)
            NfcAdapter.ACTION_CHANGE_TAG_INTENT_PREFERENCE else Settings.ACTION_NFC_SETTINGS
        try {
            current.startActivity(Intent(action))
        } catch (_: ActivityNotFoundException) {
            current.startActivity(Intent(Settings.ACTION_SETTINGS))
        }
    }

    private fun updateReader() {
        val owner = activity
        if (owner == null || !resumed || !controller.reading || adapter?.isEnabled != true) {
            disableReader()
            return
        }
        if (reader) return
        try {
            adapter.enableReaderMode(owner, { tag -> scope.launch { controller.onTag(tag) } },
                NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or
                    NfcAdapter.FLAG_READER_NFC_F or NfcAdapter.FLAG_READER_NFC_V,
                null)
            reader = true
        } catch (_: IllegalStateException) {
            controller.readerFailed()
        } catch (_: SecurityException) {
            controller.readerFailed()
        }
    }

    private fun disableReader() {
        if (!reader) return
        reader = false
        activity?.let { owner -> runCatching { adapter?.disableReaderMode(owner) } }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        events.success(controller.state.value?.wire())
    }
    override fun onCancel(arguments: Any?) { sink = null }

    override fun onActivityResumed(owner: Activity) {
        if (owner !== activity) return
        resumed = true
        controller.refreshHardware()
        updateReader()
    }
    override fun onActivityPaused(owner: Activity) {
        if (owner !== activity) return
        resumed = false
        disableReader()
    }
    override fun onActivityCreated(owner: Activity, state: Bundle?) = Unit
    override fun onActivityStarted(owner: Activity) = Unit
    override fun onActivityStopped(owner: Activity) = Unit
    override fun onActivitySaveInstanceState(owner: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(owner: Activity) { if (owner === activity) detach() }

    override fun close() {
        detach()
        controller.dismiss()
        app.unregisterActivityLifecycleCallbacks(this)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
    }
}

private fun NfcMusicUiState.wire(): Map<String, Any?> = mapOf(
    "phase" to phase.name, "label" to label, "query" to query, "loading" to loading, "problem" to problem?.name,
    "choices" to choices.map { mapOf("id" to it.mediaId, "label" to it.label, "detail" to it.detail, "album" to it.album) },
)
