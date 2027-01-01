package app.echo.echo_mobile

import android.app.Activity
import android.app.Presentation
import android.content.Context
import android.hardware.display.DisplayManager
import android.view.Display
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup
import io.flutter.embedding.engine.dart.DartExecutor

internal fun Activity.duoDisplay(): Display? {
    @Suppress("DEPRECATION")
    val own = windowManager.defaultDisplay.displayId
    return getSystemService(DisplayManager::class.java)
        .getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
        .firstOrNull { it.displayId != own && it.isValid && it.state != Display.STATE_OFF }
}

/** Only after the primary FlutterActivity has started. Never register a second playback plugin. */
internal fun Activity.createDeckEngine(function: String): FlutterEngine {
    val entry = DartExecutor.DartEntrypoint(
        FlutterInjector.instance().flutterLoader().findAppBundlePath(),
        "package:echo_mobile/main.dart", function,
    )
    val options = FlutterEngineGroup.Options(this)
        .setDartEntrypoint(entry).setAutomaticallyRegisterPlugins(false)
    return FlutterEngineGroup(this).createAndRunEngine(options)
}

internal class DuoWindow(
    parent: Context, display: Display, engine: FlutterEngine, private val onTouch: () -> Unit,
    private val onKey: (KeyEvent) -> Boolean,
    private val onMotion: (MotionEvent) -> Boolean,
    // The debug input probe measures key routing, so its window stays out of the focus chain.
    private val focusable: Boolean = true,
    private val onFocus: (Boolean) -> Unit = {},
) : Presentation(parent, display) {
    // Presentation.context owns the lower display's density and insets.
    val view = FlutterView(context, FlutterTextureView(context))

    init {
        setCancelable(false)
        window?.apply {
            clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            // Focusable on purpose. When a system window on the upper display closes, the
            // framework can hand key focus to this display; without a focusable window
            // here the keys would go to the secondary launcher hiding underneath.
            addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (!focusable) addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
        }
        // Keys never reach the engine through this view, so it must not advertise focus.
        view.defaultFocusHighlightEnabled = false
        view.attachToFlutterEngine(engine)
        setContentView(view)
    }

    // Same forwarding channel as the main window; whichever window the framework
    // focuses, the deck sees one stream of keys.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        onKey(event) || super.dispatchKeyEvent(event)

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean =
        onMotion(event) || super.dispatchGenericMotionEvent(event)

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) onTouch()
        return super.dispatchTouchEvent(event)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        onFocus(hasFocus)
    }

    fun release() {
        setOnDismissListener(null)
        view.detachFromFlutterEngine()
        dismiss()
    }
}
