package app.echo.platform

import android.net.Uri
import app.echo.android.data.LocalAudioFileTypes
import app.echo.android.data.SubsonicEndpoint
import java.security.MessageDigest
import java.security.SecureRandom
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okhttp3.Response
import okhttp3.Call
import okhttp3.EventListener
import org.json.JSONArray
import org.json.JSONObject

internal class MobileNavidrome(
    private val base: HttpUrl,
    private val username: String,
    private val password: String,
    private val apiKey: Boolean = false,
) {
    private suspend fun authenticatedUser(): String {
        if (!apiKey) {
            read("ping")
            return username
        }
        val owner = try {
            read("tokenInfo").optJSONObject("tokenInfo")?.string("username")?.takeIf(String::isNotBlank)
                ?: throw CloudFailure("navidromeBadResponse")
        } catch (failure: CloudFailure) {
            if (failure.code !in setOf("folderMissing", "navidromeUnsupported")) throw failure
            if (username.isEmpty()) {
                read("ping")
                throw CloudFailure("navidromeKeyNeedsUsername")
            }
            read("getUser", listOf("username" to username)).optJSONObject("user")?.string("username")
                ?.takeIf(String::isNotBlank) ?: throw CloudFailure("accessDenied")
        }
        if (username.isNotEmpty() && !username.equals(owner, ignoreCase = true)) throw CloudFailure("accessDenied")
        return owner
    }

    suspend fun folders(): List<Map<String, Any?>> =
        read("getMusicFolders").optJSONObject("musicFolders").rows("musicFolder").map(::summary)

    suspend fun page(
        source: String, view: String, id: String?, folder: String?, query: String,
        offset: Int, sort: String, queueIndex: Int? = null,
    ): Map<String, Any?> {
        require(offset in 0..100_000_000 && query.length <= 256 && (id?.length ?: 0) <= 4096 && (folder?.length ?: 0) <= 512)
        if (view == "playlistTracks") {
            val playlistId = requireNotNull(id)
            val response = read("getPlaylist", listOf("id" to playlistId))
            val playlist = requireNotNull(response.optJSONObject("playlist"))
            val rows = playlistRows(playlist, playlistId)
            return collectionPage(rows, source, offset, queueIndex) + mapOf(
                "playlist" to summary(playlist), "revision" to revision(playlist, rows),
                "movable" to canMove(response),
            )
        }
        if (view == "albumTracks") {
            val rows = read("getAlbum", listOf("id" to requireNotNull(id))).optJSONObject("album").rows("song")
            return collectionPage(rows, source, offset, queueIndex)
        }
        require(queueIndex == null)
        val inLibrary = folder?.let { listOf("musicFolderId" to it) }.orEmpty()
        val songView = view in setOf("tracks", "favorites", "genreTracks")
        val isSearch = view in setOf("tracks", "albums", "artists") && (query.isNotEmpty() || view == "tracks")
        val timeSort = when (sort) {
            "newest", "recent", "frequent", "alphabeticalByName" -> sort
            else -> throw IllegalArgumentException()
        }
        val (rows, serverPaged) = if (isSearch) {
            val match = when (view) { "albums" -> "album"; "artists" -> "artist"; else -> "song" }
            val params = listOf("query" to query, "artistCount" to "0", "albumCount" to "0", "songCount" to "0")
                .filterNot { it.first == match + "Count" } +
                listOf(match + "Count" to pageSize.toString(), match + "Offset" to offset.toString())
            read("search3", params + inLibrary).optJSONObject("searchResult3").rows(match) to true
        } else when (view) {
            "albums" -> read("getAlbumList2", listOf(
                "type" to timeSort, "size" to pageSize.toString(), "offset" to offset.toString(),
            ) + inLibrary).optJSONObject("albumList2").rows("album") to true
            "artists" -> artists(inLibrary, folder) to false
            "genres" -> read("getGenres", inLibrary).optJSONObject("genres").rows("genre")
                .mapNotNull { row -> row.string("value").takeIf { it.isNotBlank() && it.contains(query, ignoreCase = true) }
                    ?.let { JSONObject().put("id", it).put("name", it).put("songCount", row.optInt("songCount")) } }
                .sortedBy { it.string("name").lowercase() } to false
            "genreTracks" -> read("getSongsByGenre", listOf(
                "genre" to requireNotNull(id), "count" to pageSize.toString(), "offset" to offset.toString(),
            ) + inLibrary).optJSONObject("songsByGenre").rows("song") to true
            "playlists" -> read("getPlaylists").optJSONObject("playlists").rows("playlist")
                .filter { it.string("name").contains(query, ignoreCase = true) } to false
            "favorites", "favoriteAlbums", "favoriteArtists" -> {
                val section = when (view) { "favoriteAlbums" -> "album"; "favoriteArtists" -> "artist"; else -> "song" }
                read("getStarred2", inLibrary).optJSONObject("starred2").rows(section)
                    .filter { it.matchesSong(query) || it.string("name").contains(query, ignoreCase = true) } to false
            }
            "artistAlbums" -> read("getArtist", listOf("id" to requireNotNull(id))).optJSONObject("artist").rows("album") to false
            else -> throw IllegalArgumentException()
        }
        return pageRows(rows, source, offset, serverPaged, songView)
    }

    private suspend fun artists(inLibrary: List<Pair<String, String>>, folder: String?): List<JSONObject> = try {
        read("getArtists", inLibrary).optJSONObject("artists").rows("index").flatMap { it.rows("artist") }
    } catch (failure: CloudFailure) {
        // Navidrome returns code 70 for a catalog with no album artists and for inaccessible libraries.
        if (failure.code != "folderMissing" || (folder != null && folders().none { it["key"] == folder })) throw failure
        emptyList()
    }

    suspend fun account(source: String, view: String, offset: Int): Map<String, Any?> {
        require(offset in 0..100_000_000)
        val entries: List<Map<String, Any?>>
        var position = 0L
        var index = 0
        var queueRevision: String? = null
        when (view) {
            "queue" -> {
                val indexed = hasIndexedQueue()
                val field = if (indexed) "playQueueByIndex" else "playQueue"
                val action = if (indexed) "getPlayQueueByIndex" else "getPlayQueue"
                val response = read(action)
                val queue = response.optJSONObject(field)
                if (!response.isNull(field) && queue == null) throw CloudFailure("navidromeBadResponse")
                val rows = queue.rows("entry")
                if (rows.size > maxQueue) throw CloudFailure("directoryTooLarge")
                if (queue?.has("entry") == true && !queue.isNull("entry")) {
                    val raw = queue.get("entry")
                    if ((raw !is JSONArray && raw !is JSONObject) || (raw is JSONArray && raw.length() != rows.size))
                        throw CloudFailure("navidromeBadResponse")
                }
                position = queue?.optLong("position")?.coerceAtLeast(0) ?: 0
                val current = if (indexed) queue?.optInt("currentIndex", -1) ?: -1 else
                    rows.indexOfFirst { it.string("id") == queue?.string("current") }
                if (current in rows.indices) index = current else position = 0
                // A second client may have changed only the selected repeat or seek position.
                queueRevision = revision(JSONObject().put("changed", "$index:$position"), rows)
                entries = rows.mapIndexed { i, row -> song(row, source, i) ?: throw CloudFailure("navidromeBadResponse") }
            }
            "bookmarks" -> entries = read("getBookmarks").optJSONObject("bookmarks").rows("bookmark")
                .mapIndexedNotNull { i, row ->
                    row.optJSONObject("entry")?.let { song(it, source, i) }?.plus(mapOf(
                        "position" to row.optLong("position").coerceAtLeast(0), "comment" to row.string("comment"),
                    ))
                }
            "radio" -> entries = read("getInternetRadioStations").optJSONObject("internetRadioStations")
                .rows("internetRadioStation").map { summary(it) + mapOf(
                    "stream" to it.string("streamUrl"), "homepage" to it.string("homePageUrl"),
                ) }
            else -> throw IllegalArgumentException()
        }
        val window = if (view == "queue") entries else entries.drop(offset).take(pageSize)
        return mapOf("entries" to window, "position" to position, "index" to index, "revision" to queueRevision,
            "next" to (offset + window.size).takeIf { view != "queue" && it < entries.size })
    }

    suspend fun saveQueue(source: String, ids: List<String>, index: Int, position: Long, expected: String) {
        require(ids.size in 1..maxQueue && index in ids.indices && ids.all { it.length in 1..4096 })
        val indexed = hasIndexedQueue()
        // Subsonic has no conditional save. Re-read immediately before writing, including every occurrence.
        if (expected.isEmpty() || account(source, "queue", 0)["revision"] != expected)
            throw CloudFailure("navidromeQueueChanged")
        val fields = ids.map { "id" to it } + listOf(
            "position" to position.coerceAtLeast(0).toString(),
            if (indexed) "currentIndex" to index.toString() else "current" to ids[index],
        )
        mutate(if (indexed) "savePlayQueueByIndex" else "savePlayQueue", fields)
    }

    private suspend fun hasIndexedQueue(): Boolean = try {
        read("getOpenSubsonicExtensions").rows("openSubsonicExtensions").any { it.string("name") == "indexBasedQueue" }
    } catch (failure: CloudFailure) {
        if (failure.code !in unsupportedLyrics && failure.code != "serverError") throw failure
        false
    }

    private fun collectionPage(rows: List<JSONObject>, source: String, offset: Int, queueIndex: Int?): Map<String, Any?> {
        if (queueIndex == null) return pageRows(rows, source, offset, false, true)
        require(queueIndex in 0..100_000_000)
        val lastStart = (rows.size - playbackQueueLimit).coerceAtLeast(0)
        val start = (queueIndex - 50).coerceIn(0, lastStart)
        return pageRows(rows, source, start, false, true, playbackQueueLimit)
    }

    private fun pageRows(rows: List<JSONObject>, source: String, offset: Int, serverPaged: Boolean, songView: Boolean,
        limit: Int = pageSize,
    ): Map<String, Any?> {
        val page = if (serverPaged) rows else rows.drop(offset).take(limit)
        val next = (offset + page.size).takeIf {
            page.isNotEmpty() && (if (serverPaged) page.size == limit else it < rows.size)
        }
        val entries = if (songView) page.mapIndexedNotNull { i, row -> song(row, source, offset + i) }
            else page.map(::summary).filter { (it["key"] as String).isNotBlank() }
        return mapOf("entries" to entries, "next" to next)
    }

    private fun song(row: JSONObject, source: String, index: Int): Map<String, Any?>? {
        val id = row.string("id").takeIf(String::isNotBlank) ?: return null
        val suffix = row.string("suffix")
        val title = row.string("title").ifBlank { id }
        val name = if (suffix.isEmpty()) title else "$title.$suffix"
        val entry = CloudEntry(
            key = id, name = name, folder = false,
            mime = LocalAudioFileTypes.resolvedMimeType(name, row.string("contentType")),
            title = title, artist = row.string("artist"), album = row.string("album"),
            durationMs = row.optLong("duration").coerceIn(0, 604_800) * 1000,
            coverKey = row.string("coverArt").ifBlank { null },
        )
        return entry.toChannel(source) + mapOf(
            "starred" to row.string("starred").isNotBlank(), "index" to index,
            "albumKey" to row.string("albumId"), "artistKey" to row.string("artistId"),
            "suffix" to suffix, "bitRate" to row.optInt("bitRate"), "sampleRate" to row.optInt("samplingRate"),
            "year" to row.optInt("year"), "rating" to row.optInt("userRating").coerceIn(0, 5),
        )
    }

    suspend fun change(action: String, id: String?, name: String?, song: String?, index: Int?,
        kind: String?, rating: Int?, position: Long?, comment: String?, public: Boolean?,
        stream: String?, homepage: String?, destination: Int?, editRevision: String?,): String? {
        require((id?.length ?: 0) <= 4096 && (song?.length ?: 0) <= 4096 && (name?.length ?: 0) <= 256)
        fun playlist() = "playlistId" to requireNotNull(id)
        fun playlistName() = "name" to requireNotNull(name).trim().also { require(it.isNotEmpty()) }
        fun songId() = requireNotNull(song).also { require(it.isNotBlank()) }
        return when (action) {
            "star", "unstar" -> {
                val field = when(kind) { "album" -> "albumId"; "artist" -> "artistId"; else -> "id" }
                mutate(action, listOf(field to songId())).let { null }
            }
            "rate" -> mutate("setRating", listOf("id" to songId(),
                "rating" to requireNotNull(rating).also { require(it in 0..5) }.toString())).let { null }
            "saveBookmark" -> mutate("createBookmark", listOf("id" to songId(),
                "position" to (position ?: 0).coerceAtLeast(0).toString(), "comment" to comment.orEmpty().take(1024))).let { null }
            "deleteBookmark" -> mutate("deleteBookmark", listOf("id" to songId())).let { null }
            "saveRadio" -> {
                val url = requireNotNull(stream?.toHttpUrlOrNull())
                val optional = homepage.orEmpty().takeIf(String::isNotBlank)?.toHttpUrlOrNull()
                mutate(if (id == null) "createInternetRadioStation" else "updateInternetRadioStation",
                    listOf(playlistName(), "streamUrl" to url.toString(), "homePageUrl" to (optional?.toString() ?: "")) +
                    listOfNotNull(id?.let { "id" to it })).let { null }
            }
            "deleteRadio" -> mutate("deleteInternetRadioStation", listOf("id" to requireNotNull(id))).let { null }
            "createPlaylist" -> mutate("createPlaylist", listOf(playlistName()) +
                listOfNotNull(song?.let { "songId" to it })).optJSONObject("playlist")?.string("id")
            "renamePlaylist" -> mutate("updatePlaylist", listOf(playlist(), playlistName()) +
                listOfNotNull(comment?.let { "comment" to it.take(1024) }, public?.let { "public" to it.toString() })).let { null }
            "deletePlaylist" -> mutate("deletePlaylist", listOf("id" to requireNotNull(id))).let { null }
            "addSong" -> mutate("updatePlaylist", listOf(playlist(), "songIdToAdd" to songId())).let { null }
            "removeSong", "moveSong" -> {
                val playlistId = requireNotNull(id)
                val target = requireNotNull(index)
                val response = read("getPlaylist", listOf("id" to playlistId))
                val playlist = requireNotNull(response.optJSONObject("playlist"))
                val entries = playlistRows(playlist, playlistId)
                if (playlist.optBoolean("readonly") ||
                    playlist.string("owner").let { it.isNotEmpty() && it != username }) throw CloudFailure("accessDenied")
                if (entries.getOrNull(target)?.string("id") != songId() ||
                    revision(playlist, entries) != editRevision) throw CloudFailure("navidromePlaylistChanged")
                val expected = entries.map { it.string("id") }.toMutableList()
                if (action == "removeSong") {
                    mutate("updatePlaylist", listOf("playlistId" to playlistId, "songIndexToRemove" to target.toString()))
                    expected.removeAt(target)
                } else {
                    val to = requireNotNull(destination)
                    require(to in entries.indices && kotlin.math.abs(target - to) == 1)
                    if (!canMove(response)) throw CloudFailure("navidromeUnsupported")
                    val from = minOf(target, to)
                    moveTrack(playlistId, target, to, expected.subList(from, from + 2))
                    java.util.Collections.swap(expected, target, to)
                }
                val verified = read("getPlaylist", listOf("id" to playlistId)).optJSONObject("playlist")
                    ?.let { playlistRows(it, playlistId).map { row -> row.string("id") } }
                    ?: throw CloudFailure("navidromePlaylistChanged")
                if (verified.take(expected.size) != expected ||
                    (action == "removeSong" && verified.size != expected.size)) throw CloudFailure("navidromePlaylistChanged")
                null
            }
            else -> throw IllegalArgumentException()
        }
    }

    private fun playlistRows(playlist: JSONObject, id: String): List<JSONObject> {
        val rows = playlist.rows("entry")
        if (playlist.string("id") != id || playlist.optInt("songCount", rows.size) != rows.size ||
            rows.any { it.string("id").isEmpty() }) throw CloudFailure("navidromePlaylistChanged")
        return rows
    }

    private fun revision(playlist: JSONObject, rows: List<JSONObject>): String {
        val values = listOf(playlist.string("changed")) + rows.map { it.string("id") }
        val hash = MessageDigest.getInstance("SHA-256")
        values.forEach { value ->
            val bytes = value.toByteArray(Charsets.UTF_8)
            hash.update(java.nio.ByteBuffer.allocate(4).putInt(bytes.size).array())
            hash.update(bytes)
        }
        return hash.digest().hex()
    }

    private fun canMove(response: JSONObject): Boolean {
        if (apiKey || NavidromeZConnect.isGateway(base) || (!base.isHttps && base.host !in setOf("127.0.0.1", "::1", "localhost"))
            || !response.string("type").equals("navidrome", ignoreCase = true)) return false
        val version = response.string("serverVersion").substringBefore(' ').removePrefix("v").split('.')
        val major = version.getOrNull(0)?.toIntOrNull() ?: return false
        val minor = version.getOrNull(1)?.toIntOrNull() ?: return false
        return major >= 1 || (major == 0 && minor >= 61)
    }

    private suspend fun moveTrack(id: String, index: Int, destination: Int, expected: List<String>) {
        require(id !in setOf(".", ".."))
        val login = JSONObject().put("username", username).put("password", password)
        val auth = mutations.readCloud(Request.Builder().url(base.newBuilder().addPathSegments("auth/login").build())
            .post(login.toString().toRequestBody(jsonMime)).build()) { JSONObject(it.cloudText()) }
        val token = auth.string("token").takeIf { it.length in 1..8192 && it.all { c -> c.code in 33..126 } }
            ?: throw CloudFailure("navidromeUnsupported")
        fun resource() = base.newBuilder().addPathSegments("api/playlist").addPathSegment(id).addPathSegment("tracks")
        fun request(url: HttpUrl) = Request.Builder().url(url).header("X-ND-Authorization", "Bearer $token")
        val start = minOf(index, destination)
        val url = resource().addQueryParameter("_start", start.toString()).addQueryParameter("_end", (start + 2).toString())
            .addQueryParameter("_sort", "id").addQueryParameter("_order", "ASC").build()
        val rows = mutations.readCloud(request(url).build()) { org.json.JSONArray(it.cloudText()) }
        if (rows.length() != 2 || expected.indices.any { i ->
            val row = rows.optJSONObject(i)
            row == null || row.optInt("id") != start + i + 1 || row.string("mediaFileId") != expected[i]
        }) throw CloudFailure("navidromePlaylistChanged")
        val body = JSONObject().put("insert_before", (destination + 1).toString())
        val result = mutations.readCloud(request(resource().addPathSegment((index + 1).toString()).build())
            .put(body.toString().toRequestBody(jsonMime)).build()) { JSONObject(it.cloudText()) }
        if (result.optInt("id") != index + 1) throw CloudFailure("navidromePlaylistChanged")
    }

    suspend fun track(id: String): JSONObject =
        read("getSong", listOf("id" to id)).optJSONObject("song") ?: throw CloudFailure("folderMissing")

    suspend fun offlineSongs(kind: String, key: String): List<String> {
        require(key.length in 1..4096)
        val args = listOf("id" to key)
        val entries = when (kind) {
            "album" -> {
                val data = read("getAlbum", args).optJSONObject("album") ?: throw CloudFailure("folderMissing")
                val songs = data.rows("song")
                if (songs.size != data.optInt("songCount", songs.size)) throw CloudFailure("navidromeBadResponse")
                songs
            }
            "playlist" -> playlistRows(read("getPlaylist", args).optJSONObject("playlist") ?: throw CloudFailure("folderMissing"), key)
            "favorites" -> (read("getStarred2").optJSONObject("starred2")
                ?: throw CloudFailure("navidromeBadResponse")).rows("song")
            else -> throw IllegalArgumentException()
        }
        if (entries.size > maxQueue) throw CloudFailure("directoryTooLarge")
        return entries.map { it.string("id").takeIf(String::isNotEmpty) ?: throw CloudFailure("navidromeBadResponse") }
    }

    fun offlineRow(row: JSONObject, source: String, index: Int): Map<String, Any?>? = song(row, source, index)

    fun download(id: String): Request = request(address("download", listOf("id" to id, "format" to "raw"))).build()

    fun checkGateway(response: Response) = NavidromeZConnect.check(response)

    suspend fun lyrics(songId: String, artist: String, title: String): Map<String, Any?> {
        require(songId.length in 1..4096)
        val song = listOf("id" to songId)
        val root = try {
            read("getLyricsBySongId", song + ("enhanced" to "true"))
        } catch (error: CloudFailure) {
            if (error.code !in unsupportedLyrics) throw error
            try {
                read("getLyricsBySongId", song)
            } catch (legacy: CloudFailure) {
                if (legacy.code !in unsupportedLyrics) throw legacy
                null
            }
        }
        val versions = root?.optJSONObject("lyricsList").rows("structuredLyrics")
        if (versions.isNotEmpty()) return mapOf("structured" to versions.map(JSONObject::toString))
        val text = try {
            read("getLyrics", listOf("artist" to artist, "title" to title)).optJSONObject("lyrics")?.string("value")
        } catch (error: CloudFailure) {
            if (error.code !in unsupportedLyrics) throw error
            null
        }
        return mapOf("text" to text)
    }

    suspend fun scrobble(songId: String, submitted: Boolean, startedAt: Long) {
        mutate("scrobble", listOf("id" to songId, "submission" to submitted.toString()) +
            if (submitted) listOf("time" to startedAt.toString()) else emptyList())
    }

    suspend fun submitListen(songId: String, startedAt: Long) {
        val attempt = ReportAttempt()
        try {
            mutate("scrobble", listOf("id" to songId, "submission" to "true", "time" to startedAt.toString()), attempt)
        } catch (failure: CloudFailure) {
            val state = when {
                !attempt.started || failure.code in setOf("rateLimited", "zconnectLoginRequired") -> "pending"
                failure.code in setOf("accessDenied", "invalidInput", "folderMissing", "navidromeUnsupported") -> "rejected"
                else -> "unknown"
            }
            throw NavidromeDeliveryFailure(state)
        }
    }

    fun artworkStream(id: String, size: Int): CloudStream {
        require(id.length in 1..4096)
        return stream(address("getCoverArt", listOf("id" to id, "size" to size.coerceIn(64, 768).toString())))
    }

    suspend fun artwork(id: String, size: Int): ByteArray? {
        val request = request(address("getCoverArt", listOf("id" to id, "size" to size.coerceIn(64, 768).toString()))).build()
        return cloudDirectoryHttp.readCloud(request) { response ->
            checkGateway(response)
            if (!response.isSuccessful || response.body?.contentType()?.type != "image") return@readCloud null
            val bytes = response.body?.source() ?: return@readCloud null
            if (bytes.request(3_145_729)) null else bytes.readByteArray()
        }
    }

    fun stream(id: String, bitRate: Int): CloudStream {
        require(id.length in 1..4096)
        val format = if (bitRate == 0) listOf("format" to "raw") else
            listOf("format" to "mp3", "maxBitRate" to bitRate.toString())
        return stream(address("stream", listOf("id" to id) + format))
    }

    private fun stream(url: HttpUrl) = CloudStream(url, headers = NavidromeZConnect.requestHeaders(url))

    private fun request(url: HttpUrl) = Request.Builder().url(url).apply {
        NavidromeZConnect.requestHeaders(url).forEach { (key, value) -> header(key, value) }
    }

    private fun decodeGateway(response: Response): JSONObject {
        checkGateway(response)
        return decode(response)
    }

    private suspend fun read(action: String, args: List<Pair<String, String>> = emptyList()): JSONObject {
        return cloudDirectoryHttp.readCloud(request(address(action, args)).build(), ::decodeGateway)
    }

    private suspend fun mutate(action: String, args: List<Pair<String, String>>, attempt: ReportAttempt? = null): JSONObject {
        val auth = authentication()
        val body = FormBody.Builder().apply { (auth + args).forEach { (key, value) -> add(key, value) } }.build()
        val request = request(base.newBuilder().addPathSegments("rest/$action.view").build()).post(body)
            .tag(ReportAttempt::class.java, attempt).build()
        // A 405 explicitly rejects POST. Legacy servers may accept only GET.
        val post = mutations.readCloud(request) { if (it.code == 405) null else decodeGateway(it) }
        if (post != null) return post
        if (attempt != null) attempt.started = false
        return mutations.readCloud(this.request(address(action, args)).tag(ReportAttempt::class.java, attempt).build(), ::decodeGateway)
    }

    private class ReportAttempt { @Volatile var started = false }

    private fun authentication(): List<Pair<String, String>> {
        val pair = if (apiKey) listOf("apiKey" to password) else {
            val salt = ByteArray(16).also(random::nextBytes).hex()
            val token = MessageDigest.getInstance("MD5").digest((password + salt).toByteArray(Charsets.UTF_8)).hex()
            listOf("u" to username, "t" to token, "s" to salt)
        }
        return pair + listOf("v" to "1.16.1", "c" to "ECHO", "f" to "json")
    }

    private fun address(action: String, args: List<Pair<String, String>>): HttpUrl =
        base.newBuilder().addPathSegments("rest/$action.view").apply {
            for ((key, value) in authentication() + args) addQueryParameter(key, value)
        }.build()

    companion object {
        const val prefix = "navidrome-"
        const val playbackQueueLimit = 1000
        const val maxQueue = 25_000
        val bitRates = setOf(0, 96, 128, 192, 256, 320)
        private val jsonMime = "application/json; charset=utf-8".toMediaType()
        private const val pageSize = 60
        private val unsupportedLyrics = setOf("folderMissing", "navidromeUnsupported", "invalidInput")
        private val random = SecureRandom()
        private val mutations = cloudDirectoryHttp.newBuilder().retryOnConnectionFailure(false)
            .eventListener(object : EventListener() {
                override fun requestHeadersStart(call: Call) {
                    call.request().tag(ReportAttempt::class.java)?.started = true
                }
            }).build()

        suspend fun signIn(raw: String, username: String, password: String, apiKey: Boolean): Pair<HttpUrl, String> {
            val input = raw.trim()
            val address = (if ("://" in input) input else "http://$input").toHttpUrlOrNull()
                ?: throw CloudFailure("invalidAddress")
            if (address.encodedUsername.isNotEmpty() || address.encodedPassword.isNotEmpty() ||
                address.query != null || address.fragment != null) throw CloudFailure("invalidAddress")
            if (NavidromeZConnect.isGatewayHost(address.host) && !NavidromeZConnect.isGateway(address)) throw CloudFailure("invalidAddress")
            fun root(url: HttpUrl) = url.newBuilder().encodedPath(url.encodedPath.trimEnd('/') + "/").build()
            val direct = root(address)
            val normalized = root(SubsonicEndpoint(address.toString(), "", "").normalizedBaseUrl.toHttpUrl())
            val candidates = if (direct.encodedPath.endsWith("/rest/")) listOf(normalized, direct)
                else listOf(direct, normalized)
            var failure: CloudFailure? = null
            for (candidate in candidates.distinct()) {
                try {
                    return candidate to MobileNavidrome(candidate, username, password, apiKey).authenticatedUser()
                } catch (error: CloudFailure) {
                    if (error.code !in setOf("folderMissing", "navidromeBadResponse")) throw error
                    failure = error
                }
            }
            throw requireNotNull(failure)
        }

        internal fun decode(response: okhttp3.Response): JSONObject {
            if (response.code in setOf(410, 501)) throw CloudFailure("navidromeUnsupported")
            val text = response.cloudText(16_777_216)
            val root = runCatching { JSONObject(text).getJSONObject("subsonic-response") }.getOrNull()
                ?: throw CloudFailure("navidromeBadResponse")
            if (root.optString("status") != "ok") {
                throw CloudFailure(when (root.optJSONObject("error")?.optInt("code")) {
                    10 -> "invalidInput"
                    20, 30 -> "navidromeUnsupported"
                    40, 41, 44, 50 -> "accessDenied"
                    70 -> "folderMissing"
                    else -> "serverError"
                })
            }
            return root
        }

        private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
        private fun JSONObject?.rows(key: String): List<JSONObject> {
            val array = this?.optJSONArray(key)
            return if (array == null) listOfNotNull(this?.optJSONObject(key)) else
                (0 until array.length()).mapNotNull(array::optJSONObject)
        }
        private fun JSONObject.string(key: String) = if (isNull(key)) "" else optString(key)
        private fun JSONObject.matchesSong(query: String) =
            query.isEmpty() || listOf("title", "artist", "album").any { string(it).contains(query, ignoreCase = true) }
        private fun summary(row: JSONObject): Map<String, Any?> = mapOf(
            "key" to row.string("id"),
            "name" to row.string("name").ifBlank { row.string("title") },
            "artist" to row.string("artist"), "coverKey" to row.string("coverArt").ifBlank { null },
            "year" to row.optInt("year"), "songCount" to row.optInt("songCount"),
            "albumCount" to row.optInt("albumCount"), "owner" to row.string("owner"),
            "readOnly" to row.optBoolean("readonly"),
            "comment" to row.string("comment"), "public" to row.optBoolean("public"),
            "starred" to row.string("starred").isNotBlank(), "rating" to row.optInt("userRating").coerceIn(0, 5),
        )
    }
}

internal data class NavidromeMedia(val source: String, val key: String) {
    fun toChannel() = mapOf("sourceId" to source, "key" to key)

    companion object {
        fun from(raw: String?): NavidromeMedia? {
            val uri = raw?.let(Uri::parse) ?: return null
            val parts = uri.pathSegments
            if (uri.scheme != "echo-cloud" || uri.authority != "track" || parts.size != 2 ||
                !parts[0].startsWith(MobileNavidrome.prefix)) return null
            return NavidromeMedia(parts[0], parts[1])
        }

    }
}
