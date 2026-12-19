package app.echo.platform.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.media3.common.util.UnstableApi
import app.echo.platform.EchoPlaybackChannel
import app.echo.platform.LocalLibrary
import app.echo.android.playback.EchoPlaybackProcessRuntime

/** All six providers redraw through the shared runtime; none keeps per-instance state. */
@UnstableApi
abstract class EchoWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = redraw(context)

    override fun onDisabled(context: Context) {
        // Re-check the remaining layouts even if the last widget was removed while paused.
        val pending = goAsync()
        EchoWidgetRuntime.get(context).renderNow { pending.finish() }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        redraw(context)

    private fun redraw(context: Context) {
        val pending = goAsync()
        EchoWidgetRuntime.get(context).renderNow(force = true) { pending.finish() }
    }
}

@UnstableApi
class EchoMiniWidget : EchoWidgetProvider()

@UnstableApi
class EchoCoverWidget : EchoWidgetProvider()

@UnstableApi
class EchoControlWidget : EchoWidgetProvider()

@UnstableApi
class EchoStandardWidget : EchoWidgetProvider()

@UnstableApi
class EchoLyricsWidget : EchoWidgetProvider() {
    override fun onEnabled(context: Context) {
        EchoWidgetRuntime.get(context).lyricsPlacementChanged?.invoke(true)
    }
    override fun onDisabled(context: Context) {
        EchoWidgetRuntime.get(context).lyricsPlacementChanged?.invoke(false)
        super.onDisabled(context)
    }
}

@UnstableApi
class EchoLargeWidget : EchoWidgetProvider()

/**
 * Starts the widget runtime when the process starts, so widgets follow playback that resumed
 * from a headset button or the notification while the Flutter UI is closed.
 */
@UnstableApi
class EchoWidgetStartup : ContentProvider() {
    override fun onCreate(): Boolean {
        val context = context?.applicationContext ?: return true
        // MediaSession can start before Flutter and without a home-screen widget.
        EchoPlaybackChannel.restoreShuffleRule(context)
        val library = LocalLibrary.get(context)
        EchoPlaybackProcessRuntime.setCatalog(library.playbackCatalog)
        EchoPlaybackProcessRuntime.setSessionStore(library.playbackSessionStore)
        library.smartRadio.start()
        Handler(Looper.getMainLooper()).post { EchoWidgetRuntime.startIfPlaced(context) }
        return true
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, args: Array<out String>?, sort: String?) = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, args: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<out String>?) = 0
}
