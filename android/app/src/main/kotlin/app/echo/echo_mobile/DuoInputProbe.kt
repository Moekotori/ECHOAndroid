package app.echo.echo_mobile

import android.app.Activity
import android.hardware.input.InputManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.StandardMessageCodec
import java.io.File
import java.util.concurrent.Executors

/** P2-B: one explicit debug run, no player or plugins on the secondary engine. */
internal class DuoInputProbe(private val activity: Activity, private val exit: () -> Unit) {
    private val round = System.currentTimeMillis().toString()
    private val file = File(activity.filesDir, "duo_input_$round.log")
    private val writer = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val pad = DuoGamepad(::forward, ::trace)
    private var engine: FlutterEngine? = null
    private var window: DuoWindow? = null
    private var channel: BasicMessageChannel<Any>? = null
    private var ready = false
    private var closed = false
    private var viaView = false
    private val path get() = if (viaView) "view" else "channel"
    private var sequence = 0
    private val pending = mutableMapOf<Int, String>()

    fun start() {
        val target = activity.duoDisplay()
        trace("start round=$round display=${target?.displayId}")
        if (target == null) return
        try {
            val secondary = activity.createDeckEngine("lowerDeck")
            engine = secondary
            channel = BasicMessageChannel<Any>(
                secondary.dartExecutor.binaryMessenger, "app.echo/duo_input", StandardMessageCodec.INSTANCE,
            ).also { it.setMessageHandler(::receive) }
            val presentation = DuoWindow(
                activity, target, secondary, { touch("lower") }, ::key, ::motion, focusable = false,
            )
            window = presentation
            presentation.setOnDismissListener { close() }
            presentation.show()
            pad.attach(activity.getSystemService(InputManager::class.java))
            secondary.lifecycleChannel.appIsResumed()
        } catch (error: RuntimeException) {
            trace("start-failed ${error.javaClass.simpleName}")
            close()
        }
    }

    private fun receive(message: Any?, reply: BasicMessageChannel.Reply<Any>) {
        val data = message as? Map<*, *>
        when (data?.get("type")) {
            "ready" -> {
                ready = !closed && window?.isShowing == true
                trace("B ready=$ready path=$path round=$round")
            }
            "switch" -> {
                if (ready && pad.idle && pending.isEmpty()) viaView = !viaView
                trace("path=$path held=${!pad.idle} pending=${pending.size}")
            }
            "seen" -> {
                // FlutterView delivers through HardwareKeyboard, not the message callback.
                val key = "${data["key"]}:${data["phase"]}:${data["ms"]}"
                val seq = pending.entries.firstOrNull { it.value == key }?.key
                record(seq, data)
            }
            "exit" -> main.post(exit)
        }
        reply.reply(mapOf("round" to round, "path" to path, "ready" to ready))
    }

    private val active get() = ready && !closed && window?.view?.isAttachedToWindow == true
    fun key(event: KeyEvent) = active && pad.key(event)
    fun motion(event: MotionEvent) = active && pad.motion(event)
    fun touch(screen: String) = trace("touch=$screen path=$path")
    fun releaseKeys() = pad.release()

    private fun forward(name: String, event: KeyEvent, origin: String) {
        if (!active) return
        val phase = when {
            event.action == KeyEvent.ACTION_UP -> "up"
            event.repeatCount > 0 -> "repeat"
            else -> "down"
        }
        val seq = ++sequence
        val stamp = "$name:$phase:${event.eventTime}"
        pending[seq] = stamp
        trace("host #$seq $stamp path=$path via=$origin device=${event.deviceId} src=${event.source} code=${event.keyCode} repeat=${event.repeatCount}")
        main.postDelayed({
            if (pending.remove(seq) != null) trace("missing #$seq $stamp")
        }, 2000L)
        if (viaView) {
            // Never fall through to the channel for the same event, even if dispatch returns false.
            val accepted = window?.view?.dispatchKeyEvent(KeyEvent(event))
            if (accepted != true) trace("view rejected #$seq")
        } else {
            channel?.send(mapOf("type" to "key", "key" to name, "phase" to phase,
                "ms" to event.eventTime, "seq" to seq)) { result ->
                record(seq, result as? Map<*, *>)
            }
        }
    }

    private fun record(seq: Int?, result: Map<*, *>?) {
        if (closed) return
        val stamp = "${result?.get("key")}:${result?.get("phase")}:${result?.get("ms")}"
        val match = seq != null && pending[seq] == stamp
        if (match) pending.remove(seq)
        trace("B #$seq $stamp path=$path match=$match effect=${result?.get("effect")} count=${result?.get("count")}")
    }

    private fun trace(value: String) {
        if (closed) return
        val line = "${SystemClock.uptimeMillis()} $value\n"
        writer.execute {
            try {
                if (file.length() < 512 * 1024) file.appendText(line)
            } catch (e: java.io.IOException) {
                Log.w("DuoInput", "Cannot save input trace", e)
            }
        }
    }

    fun close() {
        if (closed) return
        trace("stop sent=$sequence pending=${pending.keys}")
        closed = true
        ready = false
        pad.detach()
        main.removeCallbacksAndMessages(null)
        channel?.setMessageHandler(null)
        channel = null
        window?.release()
        window = null
        engine?.destroy()
        engine = null
        writer.shutdown()
    }
}
