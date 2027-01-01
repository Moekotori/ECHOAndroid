package app.echo.echo_mobile

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.view.KeyEvent
import android.view.MotionEvent
import app.echo.platform.EchoLibraryPlugin
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private val platform
        get() = flutterEngine?.plugins?.get(EchoLibraryPlugin::class.java) as? EchoLibraryPlugin

    private var probe: DuoInputProbe? = null
    private var duo: DuoHost? = null

    override fun onStart() {
        super.onStart()
        if (duo == null) flutterEngine?.let { duo = DuoHost(this, it) { probe != null } }
        startProbeIfRequested()
        duo?.start()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        setIntent(intent)
        stopProbe()
        if (lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) {
            startProbeIfRequested()
        }
    }

    private fun startProbeIfRequested() {
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0 ||
            !intent.getBooleanExtra("echo_duo_input", false) || probe != null
        ) return
        probe = DuoInputProbe(this) {
            intent.removeExtra("echo_duo_input")
            stopProbe()
        }
        duo?.probeChanged()
        probe?.start()
    }

    private fun stopProbe() {
        val previous = probe ?: return
        probe = null
        previous.close()
        duo?.probeChanged()
    }

    override fun onPause() {
        probe?.releaseKeys()
        duo?.releaseKeys()
        super.onPause()
    }

    override fun onStop() {
        duo?.stop()
        stopProbe()
        super.onStop()
    }

    override fun onDestroy() {
        duo?.destroy()
        duo = null
        super.onDestroy()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        duo?.focusUpper(hasFocus)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        probe?.key(event) == true || duo?.key(event) == true || super.dispatchKeyEvent(event)

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean =
        probe?.motion(event) == true || duo?.motion(event) == true || super.dispatchGenericMotionEvent(event)

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            probe?.touch("upper")
            duo?.touchUpper()
        }
        return super.dispatchTouchEvent(event)
    }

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
