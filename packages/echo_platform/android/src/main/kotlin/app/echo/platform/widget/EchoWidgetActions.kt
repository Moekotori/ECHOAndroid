package app.echo.platform.widget

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.media3.common.util.UnstableApi

/** Pending intents behind widget buttons. Taps outside the buttons open the app. */
internal object EchoWidgetActions {
    const val Toggle = "app.echo.platform.widget.TOGGLE"
    const val Next = "app.echo.platform.widget.NEXT"
    const val Previous = "app.echo.platform.widget.PREVIOUS"
    const val Favorite = "app.echo.platform.widget.FAVORITE"
    const val Repeat = "app.echo.platform.widget.REPEAT"
    const val PlayAt = "app.echo.platform.widget.PLAY_AT"
    const val ExtraIndex = "index"

    /** Extra on the launch intent naming the page a widget tap asks for: `player` or `lyrics`. */
    const val ExtraOpen = "app.echo.platform.widget.OPEN"

    fun broadcast(context: Context, action: String, index: Int = -1): PendingIntent {
        val intent = Intent(context, EchoWidgetActionReceiver::class.java)
            .setAction(action)
            .putExtra(ExtraIndex, index)
        return PendingIntent.getBroadcast(context, (action.hashCode() * 31) + index, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun open(context: Context, kind: EchoWidgetKind): PendingIntent? {
        val target = if (kind == EchoWidgetKind.Lyrics) "lyrics" else "player"
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?.putExtra(ExtraOpen, target) ?: return null
        return PendingIntent.getActivity(context, target.hashCode(), launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
}

@UnstableApi
class EchoWidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        EchoWidgetRuntime.get(context).handle(intent.action, intent.getIntExtra(EchoWidgetActions.ExtraIndex, -1)) {
            pending.finish()
        }
    }
}
