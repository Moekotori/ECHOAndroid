package app.echo.platform

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import app.echo.android.playback.EchoPlaybackLibraryIds
import java.security.MessageDigest
import java.util.UUID

internal class EchoCollectionShortcuts(context: Context) {
    private val prefs = context.getSharedPreferences("echo-collection-shortcuts", Context.MODE_PRIVATE)
    private val shortcuts = context.getSystemService(ShortcutManager::class.java)

    fun pin(activity: Activity, library: String, id: String, label: String): Boolean {
        require(id.isNotBlank() && id.length <= 2048)
        if (!shortcuts.isRequestPinShortcutSupported) return false
        val mediaId = when (library) {
            "album" -> EchoPlaybackLibraryIds.album(id)
            "playlist" -> EchoPlaybackLibraryIds.playlist(id)
            else -> throw IllegalArgumentException("Unknown collection")
        }
        val marker = prefs.getString("marker", null) ?: UUID.randomUUID().toString().also {
            prefs.edit().putString("marker", it).apply()
        }
        val shortcutId = MessageDigest.getInstance("SHA-256").digest(mediaId.toByteArray(Charsets.UTF_8))
            .take(12).joinToString("") { "%02x".format(it) }
        val intent = Intent(activity, activity.javaClass).setAction(ACTION)
            .putExtra("marker", marker).putExtra("mediaId", mediaId)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        val info = ShortcutInfo.Builder(activity, "echo_collection_$shortcutId")
            .setShortLabel(label.trim().take(40).ifBlank { "ECHO" })
            .setIcon(Icon.createWithResource(activity, activity.applicationInfo.icon))
            .setIntent(intent).build()
        return shortcuts.requestPinShortcut(info, null)
    }

    fun requestedCollection(intent: Intent?): String? {
        if (intent?.action != ACTION) return null
        val marker = prefs.getString("marker", null) ?: return null
        if (intent.getStringExtra("marker") != marker) return null
        return intent.getStringExtra("mediaId")?.takeIf {
            it.length <= 2064 && (EchoPlaybackLibraryIds.albumKey(it) != null ||
                EchoPlaybackLibraryIds.playlistId(it) != null)
        }
    }

    private companion object {
        const val ACTION = "app.echo.android.action.PLAY_COLLECTION"
    }
}
