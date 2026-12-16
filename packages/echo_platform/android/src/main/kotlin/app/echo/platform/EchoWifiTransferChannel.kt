package app.echo.platform

import android.content.Context
import android.content.Intent
import android.net.Uri
import app.echo.android.WifiTransferSession
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

internal class EchoWifiTransferChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    private val library: LocalLibrary,
    private val choose: (MethodChannel.Result, (Uri) -> Unit) -> Unit,
) : EventChannel.StreamHandler, AutoCloseable {
    private val methods = MethodChannel(messenger, "app.echo.platform/wifi-transfer")
    private val events = EventChannel(messenger, "app.echo.platform/wifi-transfer/state")
    private var session: WifiTransferSession? = null
    private var subscription: Job? = null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            val active = session
            if (active == null) {
                result.error("wifiTransferClosed", "The Wi-Fi receiving page is closed", null)
            } else {
                when (call.method) {
                    "choose" -> choose(result) { uri -> if (session === active) active.choose(uri) }
                    "start" -> { active.start(); result.success(null) }
                    "stop" -> { active.stop(); result.success(null) }
                    "scan" -> { active.scan(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        onCancel(null)
        val next = WifiTransferSession(context) { uri ->
            scope.launch {
                try {
                    val folder = library.registerFolder(uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    library.startScan(requireNotNull(folder["id"] as? String), forceMetadataRead = false)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    sink.error("wifiTransferScan", "Could not scan the receiving directory", null)
                }
            }
        }
        session = next
        subscription = scope.launch {
            next.state.collect { state ->
                sink.success(mapOf(
                    "phase" to state.phase, "directory" to state.directory, "address" to state.address,
                    "pairingCode" to state.pairingCode, "receiving" to state.receiving, "completed" to state.completed,
                    "failed" to state.failed, "error" to state.error, "results" to state.results.map {
                        mapOf("name" to it.name, "success" to it.success)
                    },
                ))
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        subscription?.cancel()
        subscription = null
        session?.close()
        session = null
    }

    override fun close() {
        onCancel(null)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
    }
}
