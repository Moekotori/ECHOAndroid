package app.echo.echo_mobile

import android.app.Activity
import android.app.Presentation
import android.content.Context
import android.hardware.display.DisplayManager
import android.view.Display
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
) : Presentation(parent, display) {
    // Presentation.context owns the lower display's density and insets.
    val view = FlutterView(context, FlutterTextureView(context))

    init {
        setCancelable(false)
        window?.apply {
            clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        view.attachToFlutterEngine(engine)
        setContentView(view)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) onTouch()
        return super.dispatchTouchEvent(event)
    }

    fun release() {
        setOnDismissListener(null)
        view.detachFromFlutterEngine()
        dismiss()
    }
}
