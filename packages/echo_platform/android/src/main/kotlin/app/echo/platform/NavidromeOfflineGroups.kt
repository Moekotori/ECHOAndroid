package app.echo.platform

import android.util.AtomicFile
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/** A first download is resumable. A refresh must not displace a working group with partial files. */
internal suspend fun refreshOfflineGroup(
    songs: List<String>,
    hasPrevious: Boolean,
    publish: () -> Unit,
    fetch: suspend (String) -> Unit,
): Int {
    if (!hasPrevious) publish()
    val saved = HashSet<String>()
    for (song in songs.distinct()) {
        try {
            fetch(song)
            saved.add(song)
        } catch (failure: CloudFailure) {
            if (failure.code != "folderMissing") throw failure
        }
    }
    val ready = songs.count { it in saved }
    if (hasPrevious && ready == songs.size) publish()
    return ready
}

internal class NavidromeOfflineGroups(private val directory: File, private val source: String) {
    data class Group(val token: String, val kind: String, val remoteKey: String, val title: String, val songs: List<String>)

    fun all(): List<Group> = directory.listFiles().orEmpty().mapNotNull { file ->
        file.name.takeIf { it.matches(groupPattern) }?.let(::read)
    }.sortedWith(compareBy({ it.title.lowercase() }, { it.token }))

    fun read(token: String): Group? {
        require(token.matches(groupPattern))
        val json = NavidromeOfflineDocuments.read(File(directory, token)) ?: return null
        val rows = json.getJSONArray("songs")
        return Group(token, json.getString("kind"), json.getString("key"), json.getString("title"),
            List(rows.length(), rows::getString))
    }

    fun put(kind: String, key: String, title: String, songs: List<String>): Group {
        require(kind in setOf("album", "playlist", "favorites") && key.length in 1..4096 &&
            songs.size <= 25_000 && (songs.isNotEmpty() || kind == "favorites"))
        val token = token(source, kind, key)
        if (!directory.isDirectory && !directory.mkdirs()) throw CloudFailure("saveFailed")
        if (!File(directory, token).isFile && directory.listFiles().orEmpty().count { it.name.matches(groupPattern) } >= 512) {
            throw CloudFailure("directoryTooLarge")
        }
        NavidromeOfflineDocuments.write(AtomicFile(File(directory, token)), JSONObject()
            .put("kind", kind).put("key", key).put("title", title.take(512)).put("songs", JSONArray(songs)))
        return Group(token, kind, key, title, songs)
    }

    fun remove(token: String) {
        require(token.matches(groupPattern))
        AtomicFile(File(directory, token)).delete()
    }

    companion object {
        private val groupPattern = Regex("[A-Za-z0-9_-]{43}")

        fun token(source: String, kind: String, key: String) = cloudTrackId(source, "$kind:$key").substringAfterLast(':')
    }
}
