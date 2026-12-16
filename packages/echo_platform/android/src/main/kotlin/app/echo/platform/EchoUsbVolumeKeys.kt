package app.echo.platform

import android.content.Context
import android.view.KeyEvent
import androidx.media3.common.util.UnstableApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/** 前台音量键：USB 独占时改 USB 输出音量，并把结果推给界面显示。 */
@UnstableApi
internal class EchoUsbVolumeKeys(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val output = EchoPlaybackOutput.get(context)
    private val events = EventChannel(messenger, "app.echo.platform/playback/volume-keys")
    private var sink: EventChannel.EventSink? = null
    private val pressed = HashSet<Int>(2)

    init {
        events.setStreamHandler(this)
    }

    fun down(keyCode: Int, repeat: Int): Boolean {
        val direction = when (keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> 1
            KeyEvent.KEYCODE_VOLUME_DOWN -> -1
            else -> return false
        }
        val feedback = output.usbVolumeKey(direction) ?: return false
        // 锁定时长按只提示一次。
        if (repeat == 0 || feedback["locked"] != true) sink?.success(feedback)
        pressed += keyCode
        return true
    }

    /** 按下时被吃掉的键，抬起也吃掉，免得系统再播一次音量提示音。 */
    fun up(keyCode: Int): Boolean = pressed.remove(keyCode)

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        this.sink = sink
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun close() {
        events.setStreamHandler(null)
        sink = null
        pressed.clear()
    }
}
