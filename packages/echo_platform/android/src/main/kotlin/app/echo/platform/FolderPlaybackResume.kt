package app.echo.platform

import android.content.Context
import android.os.SystemClock
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import app.echo.android.playback.queueContext
import org.json.JSONObject

@UnstableApi
internal class FolderPlaybackResume(context: Context) {
    data class Point(val id: String, val positionMs: Long)

    private val preferences = context.getSharedPreferences("echo_folder_resume", Context.MODE_PRIVATE)
    private var last: Pair<String, Point>? = null
    private var writtenAt = 0L

    fun read(folder: String): Point? = preferences.getString(source(folder), null)?.let { value ->
        runCatching {
            val entry = JSONObject(value)
            Point(entry.getString("id"), entry.getLong("positionMs"))
        }.getOrNull()
    }

    fun record(item: MediaItem?, positionMs: Long, force: Boolean = false) {
        val queue = item?.queueContext() ?: return
        val scope = queue.source?.takeIf { it.startsWith(prefix) } ?: return
        val point = Point(queue.sourceTrackId ?: item.mediaId, positionMs.coerceAtLeast(0))
        val now = SystemClock.elapsedRealtime()
        val previous = last
        if (previous == (scope to point)) return
        if (!force && previous != null && previous.first == scope && previous.second.id == point.id && now - writtenAt < 5_000) return
        last = scope to point
        writtenAt = now
        preferences.edit().putString(scope, JSONObject().put("id", point.id).put("positionMs", point.positionMs).toString()).apply()
    }

    companion object {
        private const val prefix = "echo-folder:"
        fun source(folder: String): String = prefix + folder
    }
}
