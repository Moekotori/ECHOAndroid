package app.echo.echo_mobile

import android.hardware.input.InputManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent

/** Only gamepad buttons and the digital hat. Leave keyboard, volume and analog sticks alone. */
internal class DuoGamepad(
    private val send: (String, KeyEvent, String) -> Unit,
    private val trace: (String) -> Unit,
) : InputManager.InputDeviceListener {
    private data class Held(val event: KeyEvent, val origin: String, var repeats: Int = 0)

    private val handler = Handler(Looper.getMainLooper())
    private val held = mutableMapOf<Pair<Int, String>, Held>()
    val idle get() = held.isEmpty()

    private var input: InputManager? = null

    fun attach(manager: InputManager) {
        if (input != null) return
        manager.registerInputDeviceListener(this, handler)
        input = manager
    }

    fun detach() {
        input?.unregisterInputDeviceListener(this)
        input = null
        release()
    }

    override fun onInputDeviceAdded(deviceId: Int) = Unit
    override fun onInputDeviceChanged(deviceId: Int) = Unit
    override fun onInputDeviceRemoved(deviceId: Int) {
        // An unplugged controller never sends the final neutral hat event.
        val iterator = held.iterator()
        while (iterator.hasNext()) {
            val (id, press) = iterator.next()
            if (id.first != deviceId) continue
            iterator.remove()
            send(id.second, KeyEvent.changeAction(press.event, KeyEvent.ACTION_UP), "disconnect")
        }
    }

    fun key(event: KeyEvent): Boolean {
        val name = when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> "up"
            KeyEvent.KEYCODE_DPAD_DOWN -> "down"
            KeyEvent.KEYCODE_DPAD_LEFT -> "left"
            KeyEvent.KEYCODE_DPAD_RIGHT -> "right"
            KeyEvent.KEYCODE_BUTTON_A, KeyEvent.KEYCODE_DPAD_CENTER -> "A"
            KeyEvent.KEYCODE_BUTTON_B -> "B"
            KeyEvent.KEYCODE_BUTTON_X -> "X"
            KeyEvent.KEYCODE_BUTTON_Y -> "Y"
            KeyEvent.KEYCODE_BUTTON_L1 -> "L1"
            KeyEvent.KEYCODE_BUTTON_R1 -> "R1"
            KeyEvent.KEYCODE_BUTTON_L2 -> "L2"
            else -> return false
        }
        // Some Android controllers report KEYBOARD on each key, but GAMEPAD on the device.
        if (!event.isFromSource(InputDevice.SOURCE_GAMEPAD) &&
            !event.isFromSource(InputDevice.SOURCE_JOYSTICK) &&
            event.device?.supportsSource(InputDevice.SOURCE_GAMEPAD) != true &&
            event.device?.supportsSource(InputDevice.SOURCE_JOYSTICK) != true
        ) return false
        if (event.action != KeyEvent.ACTION_DOWN && event.action != KeyEvent.ACTION_UP) return false
        route(name, event, "key")
        return true
    }

    private fun route(name: String, event: KeyEvent, origin: String) {
        val id = event.deviceId to name
        val previous = held[id]
        val down = event.action == KeyEvent.ACTION_DOWN
        when {
            previous == null && down && event.repeatCount == 0 -> held[id] = Held(KeyEvent(event), origin)
            previous == null || previous.origin != origin || previous.event.keyCode != event.keyCode -> {
                trace("ignored alias/orphan name=$name code=${event.keyCode} action=${event.action} from=$origin")
                return
            }
            !down -> held.remove(id)
            event.repeatCount == 0 -> {
                trace("ignored duplicate down name=$name code=${event.keyCode} from=$origin")
                return
            }
        }
        send(name, event, origin)
    }

    // Consuming the actual hat motion prevents Android from also synthesizing D-pad keys.
    fun motion(event: MotionEvent): Boolean {
        if (!event.isFromSource(InputDevice.SOURCE_JOYSTICK) || event.actionMasked != MotionEvent.ACTION_MOVE) {
            return false
        }
        val device = event.deviceId
        var handled = false
        for (sample in 0..event.historySize) {
            fun axis(axis: Int) = if (sample == event.historySize) event.getAxisValue(axis)
                else event.getHistoricalAxisValue(axis, sample)
            val x = axis(MotionEvent.AXIS_HAT_X)
            val y = axis(MotionEvent.AXIS_HAT_Y)
            val time = if (sample == event.historySize) event.eventTime else event.getHistoricalEventTime(sample)
            fun direction(name: String, code: Int, active: Boolean) {
                val heldKey = held[device to name]
                if (!active && heldKey?.origin != "hat") return
                handled = true
                if (active && heldKey != null) return
                if (active) {
                    val press = KeyEvent(time, time, KeyEvent.ACTION_DOWN, code, 0, 0, device, 0, 0, InputDevice.SOURCE_DPAD)
                    route(name, press, "hat")
                    repeatHat(device to name, held.getValue(device to name))
                } else {
                    val press = heldKey!!.event
                    route(name, KeyEvent.changeAction(KeyEvent.changeTimeRepeat(press, time, 0), KeyEvent.ACTION_UP), "hat")
                }
            }
            direction("up", KeyEvent.KEYCODE_DPAD_UP, y < -0.5f)
            direction("down", KeyEvent.KEYCODE_DPAD_DOWN, y > 0.5f)
            direction("left", KeyEvent.KEYCODE_DPAD_LEFT, x < -0.5f)
            direction("right", KeyEvent.KEYCODE_DPAD_RIGHT, x > 0.5f)
        }
        return handled
    }

    private fun repeatHat(id: Pair<Int, String>, press: Held) {
        handler.postDelayed({
            if (held[id] !== press) return@postDelayed
            val repeat = KeyEvent.changeTimeRepeat(press.event, SystemClock.uptimeMillis(), ++press.repeats)
            send(id.second, repeat, "hat")
            repeatHat(id, press)
        }, if (press.repeats == 0) 450L else 150L)
    }

    fun release() {
        handler.removeCallbacksAndMessages(null)
        for ((id, press) in held) {
            send(id.second, KeyEvent.changeAction(press.event, KeyEvent.ACTION_UP), "cancel")
        }
        held.clear()
    }
}
