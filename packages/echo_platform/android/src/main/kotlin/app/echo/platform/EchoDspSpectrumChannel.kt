package app.echo.platform

import app.echo.android.playback.EchoDspSpectrumTap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class EchoDspSpectrumChannel(messenger: BinaryMessenger, private val scope: CoroutineScope) :
    EventChannel.StreamHandler {
    private val events = EventChannel(messenger, "app.echo.platform/playback/dsp-spectrum")
    private var capture: EchoDspSpectrumTap.Session? = null
    private var job: Job? = null

    init { events.setStreamHandler(this) }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        onCancel(null)
        val session = EchoDspSpectrumTap.Session()
        capture = session
        EchoDspSpectrumTap.session = session
        job = scope.launch {
            val analyzer = withContext(Dispatchers.Default) { DspSpectrumAnalyzer() }
            var emptyPolls = 0
            while (isActive) {
                delay(100)
                val result = withContext(Dispatchers.Default) {
                    session.take()?.let(analyzer::analyze)
                }
                if (result != null) {
                    emptyPolls = 0
                    sink.success(mapOf(
                        "maxHz" to result.maxHz,
                        "before" to result.before,
                        "after" to result.after,
                        "clippedSamples" to result.clippedSamples,
                        "outputPeakDbfs" to result.outputPeakDbfs,
                        "outputRmsDbfs" to result.outputRmsDbfs,
                        "inputRmsDbfs" to result.inputRmsDbfs,
                        "outputLeftPeakDbfs" to result.outputLeftPeakDbfs,
                        "outputRightPeakDbfs" to result.outputRightPeakDbfs,
                    ))
                } else if (++emptyPolls == 4) {
                    sink.success(null)
                }
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        job?.cancel()
        job = null
        if (EchoDspSpectrumTap.session === capture) EchoDspSpectrumTap.session = null
        capture = null
    }

    fun close() {
        onCancel(null)
        events.setStreamHandler(null)
    }
}
