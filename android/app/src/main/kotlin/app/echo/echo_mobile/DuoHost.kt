package app.echo.echo_mobile

import android.app.Activity
import android.content.pm.ApplicationInfo
import android.hardware.display.DisplayManager
import android.hardware.input.InputManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Display
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.StandardMessageCodec
import java.io.File
import java.util.concurrent.Executors

/** Owns the secondary display only. All player operations are handled by the main Dart isolate. */
internal class DuoHost(
    private val activity: Activity,
    engine: FlutterEngine,
    private val probing: () -> Boolean,
) : DisplayManager.DisplayListener {
    private val main = Handler(Looper.getMainLooper())
    private val displays = activity.getSystemService(DisplayManager::class.java)
    private val primary = bridge(engine)
    private var deck: BasicMessageChannel<Any>? = null
    private var secondary: FlutterEngine? = null
    private var window: DuoWindow? = null
    private var started = false
    private var requested = false
    private var ready = false
    private var generation = 0L
    private var retries = 0
    private var lastAvailable: Boolean? = null
    private val debug = activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    private val writer = if (debug) Executors.newSingleThreadExecutor() else null
    private val traceFile = File(activity.filesDir, "duo_session_${System.currentTimeMillis()}.log")
    private val pad = DuoGamepad(::forward, ::trace)
    private val refresh = Runnable { reconcile() }
    private val timeout = Runnable { if (!ready && secondary != null) end("timeout") }

    private fun bridge(engine: FlutterEngine) = BasicMessageChannel<Any>(
        engine.dartExecutor.binaryMessenger, "app.echo/duo_bridge", StandardMessageCodec.INSTANCE,
    )

    init {
        primary.setMessageHandler { message, reply ->
            val data = message as? Map<*, *>
            when (data?.get("type")) {
                "status" -> {
                    val launch = debug && activity.intent.getBooleanExtra("echo_duo", false)
                    if (launch) activity.intent.removeExtra("echo_duo")
                    reply.reply(mapOf("available" to available(), "launch" to launch))
                }
                "start" -> {
                    if (!available() || requested && secondary != null) {
                        reply.reply(false)
                    } else {
                        requested = true
                        retries = 0
                        reply.reply(true)
                        schedule(0)
                    }
                }
                "exit" -> {
                    reply.reply(true)
                    end("exit")
                }
                "playback", "queueSnapshot", "queueIndex", "queueError", "output", "locale", "lyrics" -> {
                    val current = deck
                    if (current == null || (data["engineId"] as? Number)?.toLong() != generation) {
                        reply.reply(false)
                    } else {
                        if (data["type"] == "queueSnapshot") {
                            trace("queue rev=${data["revision"]} index=${data["currentIndex"]} size=${(data["items"] as? List<*>)?.size}")
                        } else if (data["type"] == "output") {
                            // Dart sends this only when something changed.
                            trace("output ${data["device"]} ${data["mode"]} ${data["format"] ?: "-"}")
                        } else if (data["type"] == "lyrics") {
                            // The upper screen entered or left plain lyrics; the deck shows its pager.
                            trace("lyrics static=${data["static"]}")
                        }
                        current.send(data)
                        reply.reply(true)
                    }
                }
                else -> reply.reply(null)
            }
        }
    }

    private fun available() = started && !probing() && activity.duoDisplay() != null

    fun start() {
        if (started) return
        started = true
        displays.registerDisplayListener(this, main)
        reconcile()
    }

    fun stop() {
        if (!started) return
        started = false
        displays.unregisterDisplayListener(this)
        lastAvailable = null
        if (requested || secondary != null) {
            detach("background")
        } else {
            main.removeCallbacksAndMessages(null)
        }
    }

    fun destroy() {
        stop()
        primary.setMessageHandler(null)
        writer?.shutdown()
    }

    fun probeChanged() {
        if (probing()) end("probe")
        lastAvailable = null
        schedule(0)
    }

    override fun onDisplayAdded(id: Int) = schedule(250)
    override fun onDisplayChanged(id: Int) = schedule(150)
    override fun onDisplayRemoved(id: Int) {
        if (id == window?.display?.displayId) detach("removed")
        schedule(150)
    }

    private fun schedule(delay: Long) {
        if (!started) return
        main.removeCallbacks(refresh)
        main.postDelayed(refresh, delay)
    }

    private fun reconcile() {
        if (!started || activity.isFinishing || activity.isDestroyed) return
        val display = if (probing()) null else activity.duoDisplay()
        val available = display != null
        if (available != lastAvailable) {
            lastAvailable = available
            primary.send(mapOf("type" to "available", "available" to available))
        }
        if (display == null) {
            if (secondary != null) detach("removed")
            return
        }
        if (!requested || window?.display?.displayId == display.displayId && window?.isShowing == true) return
        if (secondary != null) detach("replaced")
        val id = ++generation
        trace("opening display=${display.displayId}")
        try {
            val engine = activity.createDeckEngine("duoConsole")
            secondary = engine
            val channel = bridge(engine)
            deck = channel
            channel.setMessageHandler { message, reply ->
                if (channel !== deck) reply.reply(null)
                else fromDeck(id, message as? Map<*, *>, reply)
            }
            val panel = DuoWindow(
                activity, display, engine, { trace("touch lower") }, ::deckKey, ::motion,
            ) { trace("focus lower=$it") }
            window = panel
            panel.setOnDismissListener {
                if (window === panel) {
                    detach("dismissed")
                    schedule(250)
                }
            }
            panel.show()
            pad.attach(activity.getSystemService(InputManager::class.java))
            engine.lifecycleChannel.appIsResumed()
            main.postDelayed(timeout, 8000)
        } catch (_: WindowManager.InvalidDisplayException) {
            if (retries++ == 0) {
                detach("retry")
                schedule(400)
            } else end("invalidDisplay")
        } catch (error: RuntimeException) {
            trace("failure ${error.javaClass.simpleName}")
            end("launchFailed")
        }
    }

    private fun fromDeck(id: Long, data: Map<*, *>?, reply: BasicMessageChannel.Reply<Any>) {
        when (data?.get("type")) {
            "ready" -> {
                if (data["proto"] != 3 || window?.isShowing != true) {
                    reply.reply(null)
                    end("protocol")
                    return
                }
                reply.reply(id)
                primary.send(mapOf("type" to "ready", "engineId" to id)) { accepted ->
                    if (id != generation || deck == null) return@send
                    if (accepted != true) {
                        end("unavailable")
                        return@send
                    }
                    main.removeCallbacks(timeout)
                    retries = 0
                    ready = true
                    trace("ready")
                }
            }
            "exit" -> {
                reply.reply(true)
                main.post { if (id == generation && deck != null) end("exit") }
            }
            "command", "refresh" -> {
                if ((data["engineId"] as? Number)?.toLong() != id || !ready) {
                    reply.reply(null)
                    return
                }
                val request = data["requestId"]
                trace("command #$request ${data["action"]} index=${data["index"]} pos=${data["positionMs"]}")
                primary.send(data) { response ->
                    if (id == generation && deck != null) {
                        trace("result #$request ok=${(response as? Map<*, *>)?.get("ok")}")
                        reply.reply(response)
                    }
                }
            }
            "query" -> {
                if ((data["engineId"] as? Number)?.toLong() != id || !ready) {
                    reply.reply(null)
                    return
                }
                val request = data["requestId"]
                val what = data["what"]
                // The panel polls once a second while open. Tracing that would
                // bury the key trail, so only a query the user caused is logged.
                val logged = data["poll"] != true
                primary.send(data) { response ->
                    if (id == generation && deck != null) {
                        if (logged) trace("query #$request $what ok=${(response as? Map<*, *>)?.get("ok")}")
                        reply.reply(response)
                    }
                }
            }
            else -> reply.reply(null)
        }
    }

    private fun end(reason: String) {
        requested = false
        detach(reason)
        schedule(0)
    }

    private fun detach(reason: String) {
        main.removeCallbacksAndMessages(null)
        ready = false
        pad.detach()
        deck?.setMessageHandler(null)
        deck = null
        val panel = window
        window = null
        panel?.release()
        secondary?.destroy()
        secondary = null
        trace("detached reason=$reason")
        primary.send(mapOf("type" to "detached", "reason" to reason, "engineId" to generation))
    }

    private val active get() = ready && started && window?.view?.isAttachedToWindow == true

    // A focused Presentation does not dispatch volume keys to MainActivity.
    // Keep USB volume and matching key-up handling on the primary engine.
    private fun deckKey(event: KeyEvent): Boolean {
        val code = event.keyCode
        if (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN) {
            return key(event)
        }
        return when (event.action) {
            KeyEvent.ACTION_DOWN -> activity.onKeyDown(code, event)
            KeyEvent.ACTION_UP -> activity.onKeyUp(code, event)
            else -> false
        }
    }

    fun key(event: KeyEvent) = active && pad.key(event)
    fun motion(event: MotionEvent) = active && pad.motion(event)
    fun releaseKeys() = pad.release()
    fun touchUpper() { if (active) trace("touch upper") }
    fun focusUpper(hasFocus: Boolean) { if (active) trace("focus upper=$hasFocus") }

    private fun forward(key: String, event: KeyEvent, origin: String) {
        if (!active) return
        val phase = when {
            event.action == KeyEvent.ACTION_UP -> "up"
            event.repeatCount > 0 -> "repeat"
            else -> "down"
        }
        val id = generation
        val stamp = "$key:$phase:${event.eventTime}"
        trace("host $stamp via=$origin")
        deck?.send(mapOf("type" to "key", "key" to key, "phase" to phase, "engineId" to id)) {
            if (generation == id && deck != null) trace("B $stamp effect=$it")
        }
    }

    private fun trace(message: String) {
        val output = writer ?: return
        if (output.isShutdown) return
        val line = "${SystemClock.uptimeMillis()} deck=$generation $message\n"
        output.execute {
            try {
                if (traceFile.length() < 512 * 1024) traceFile.appendText(line)
            } catch (_: java.io.IOException) {
                // Diagnostics must never interrupt playback.
            }
        }
    }
}
