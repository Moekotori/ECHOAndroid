package app.echo.platform

import android.content.Context
import android.net.Uri
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Contains only successfully published device-file handles and display metadata. */
internal class OfflineAudioIndex(context: Context) {
    private val prefs = context.getSharedPreferences("echo-offline-audio", Context.MODE_PRIVATE)

    private fun records(): List<JSONObject> {
        val value = JSONArray(prefs.getString("tracks", "[]"))
        return List(value.length(), value::getJSONObject)
    }

    fun record(file: Map<String, Any>, source: String) = synchronized(lock) {
        val row = JSONObject(file).put("source", source).put("id", UUID.randomUUID().toString())
        val current = records().filterNot { it.optString("handle") == row.getString("handle") }
        prefs.edit().putString("tracks", JSONArray((listOf(row) + current).take(4096)).toString()).apply()
    }

    fun rows(): List<Map<String, Any>> = synchronized(lock) {
        records().map {
            mapOf("id" to it.getString("id"), "name" to it.getString("name"),
                "source" to it.getString("source"), "size" to it.getLong("size"))
        }
    }

    fun uri(id: String): Uri? = synchronized(lock) {
        records().firstOrNull { it.getString("id") == id }?.getString("handle")?.let(Uri::parse)
    }

    private companion object { val lock = Any() }
}

@UnstableApi
internal class OfflineAudioDownloads(
    private val context: Context,
    library: LocalLibrary,
) {
    private val files = EchoSongFiles(context, library)
    private val index = OfflineAudioIndex(context)

    suspend fun download(source: String, key: String, name: String) = withContext(Dispatchers.IO) {
        val cue = CloudCueKey.parse(key)
        val wave = cue?.let { app.echo.android.playback.EchoCueWave.render(context, it.uri(source)) }
        val input: androidx.media3.datasource.DataSource = if (wave == null) CloudMediaDataSource(context, MobileCloudLibrary.get(context))
            else androidx.media3.datasource.FileDataSource()
        try {
            val length = input.open(DataSpec(if (wave == null) Uri.parse(cloudMediaUri(source, key)) else Uri.fromFile(wave)))
            if (length <= 0) throw LibraryFailure("offlineUnknownSize", "The server did not provide the audio size")
            val safeName = if (cue != null) movementName(cue.number, name.substringBeforeLast('.')) else name.map { if (it.isISOControl() || it in "/\\:*?\"<>|") '_' else it }.joinToString("")
            files.begin(safeName, length).use { pending ->
                val buffer = ByteArray(SONG_CHUNK_BYTES)
                var remaining = length
                while (remaining > 0) {
                    ensureActive()
                    val count = input.read(buffer, 0, minOf(remaining, buffer.size.toLong()).toInt())
                    if (count <= 0) throw LibraryFailure("offlineIncomplete", "The server ended the download early")
                    pending.write(if (count == buffer.size) buffer else buffer.copyOf(count))
                    remaining -= count
                }
                ensureActive()
                index.record(pending.commit(), "network")
            }
        } finally {
            runCatching { input.close() }
        }
    }
}
