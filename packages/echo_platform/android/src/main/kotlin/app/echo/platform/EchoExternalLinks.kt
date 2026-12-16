package app.echo.platform

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Opens http(s) links in the user's browser or the matching app (e.g. Steam). */
internal class EchoExternalLinks(
    private val context: Context,
    messenger: BinaryMessenger,
    private val activity: () -> Activity?,
) {
    private val channel = MethodChannel(messenger, "app.echo.platform/links")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> result.success(open(call.argument<String>("url")))
                else -> result.notImplemented()
            }
        }
    }

    private fun open(url: String?): Boolean {
        val uri = url?.let(Uri::parse) ?: return false
        if (uri.scheme != "https" && uri.scheme != "http") return false
        val intent = Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
        val host = activity()
        return try {
            if (host != null) {
                host.startActivity(intent)
            } else {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }
}
