package app.echo.echo_mobile

import android.view.KeyEvent
import app.echo.platform.EchoLibraryPlugin
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private val platform
        get() = flutterEngine?.plugins?.get(EchoLibraryPlugin::class.java) as? EchoLibraryPlugin

    /** 投送时调投送设备；USB 独占时调 USB 输出；其余交给系统媒体音量。 */
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        val adjustment = when (keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> 0.05f
            KeyEvent.KEYCODE_VOLUME_DOWN -> -0.05f
            else -> return super.onKeyDown(keyCode, event)
        }
        val platform = platform
        return platform?.adjustCastVolume(adjustment) == true ||
            platform?.usbVolumeKeyDown(keyCode, event?.repeatCount ?: 0) == true ||
            super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean =
        platform?.usbVolumeKeyUp(keyCode) == true || super.onKeyUp(keyCode, event)
}
