package app.echo.platform

import java.security.MessageDigest
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

internal class CloudMediaCatalog(
    val kind: String,
    private val id: String,
    private val root: HttpUrl,
    private val user: String,
    private val secret: String,
) {
    private val access = Mutex()
    private var session: Session? = null
    private val fn get() = kind == "fnMusic"

    private class Session(val headers: Map<String, String>, val userId: String? = null)

    suspend fun browse(folder: String?, cursor: String?): CloudDirectory {
        val offset = cursor?.toIntOrNull() ?: 0
        require(offset in 0..1_000_000 && (cursor == null || cursor == offset.toString()) &&
            (folder?.length ?: 0) <= 4096)
        return authorized { if (fn) fnBrowse(offset, it) else mediaBrowse(folder, offset, it) }
    }

    suspend fun stream(key: String, rejected: CloudStream? = null): CloudStream {
        require(key.length in 1..4096 && key !in setOf(".", ".."))
        val auth = session(rejected?.headers)
        val url = if (fn) address("music/api/v1/track/stream", "guid" to key) else
            root.newBuilder().addPathSegment("Audio").addPathSegment(key).addPathSegment("stream")
                .addQueryParameter("static", "true").build()
        return CloudStream(url, headers = auth.headers)
    }

    suspend fun artworkStream(key: String, size: Int, rejected: CloudStream? = null): CloudStream {
        require(key.length in 1..4096 && key !in setOf(".", ".."))
        val auth = session(rejected?.headers)
        return CloudStream(artworkAddress(key, size), headers = auth.headers)
    }

    private fun artworkAddress(key: String, size: Int): HttpUrl =
        if (fn) address("music/api/v1/static/cover", "coverId" to key, "size" to "512") else
            root.newBuilder().addPathSegment("Items").addPathSegment(key).addPathSegments("Images/Primary")
                .addQueryParameter("maxWidth", size.coerceIn(64, 768).toString()).build()

    suspend fun artwork(key: String, size: Int): ByteArray? = authorized { auth ->
        if (key.isEmpty() || key.length > 4096 || key in setOf(".", "..")) return@authorized null
        val url = artworkAddress(key, size)
        cloudDirectoryHttp.readCloud(request(url, auth)) { response ->
            if (response.code in listOf(401, 403)) throw CloudFailure("accessDenied")
            val body = response.body
            if (!response.isSuccessful || body?.contentType()?.type != "image") return@readCloud null
            val source = body.source()
            if (source.request(3_145_729)) null else source.readByteArray()
        }
    }

    private suspend fun <T> authorized(call: suspend (Session) -> T): T {
        val auth = session()
        return try {
            call(auth)
        } catch (failure: CloudFailure) {
            if (failure.code != "accessDenied" || user.isEmpty()) throw failure
            call(session(auth.headers))
        }
    }

    private suspend fun session(rejected: Map<String, String>? = null): Session = access.withLock {
        session?.takeIf { it.headers != rejected }?.let { return@withLock it }
        val next = when {
            fn -> {
                val device = digest("ECHO-fnmusic:$id").take(32)
                val payload = JSONObject().put("username", user).put("password", digest(secret)).put("deviceId", device)
                val data = json(Request.Builder().url(address("music/api/v1/user/password-login"))
                    .post(payload.toString().toRequestBody(jsonMime)).build()).optJSONObject("data")
                val token = data?.text("userToken")?.takeIf { it.length in 1..4096 } ?: throw CloudFailure("accessDenied")
                val value = java.net.URLEncoder.encode(token, "UTF-8")
                Session(mapOf("Cookie" to "music-token=$value"))
            }
            user.isEmpty() -> Session(mapOf("X-Emby-Token" to secret))
            else -> {
                val body = JSONObject().put("Username", user).put("Pw", secret)
                val scheme = if (kind == "emby") "Emby" else "MediaBrowser"
                val response = json(Request.Builder().url(address("Users/AuthenticateByName"))
                    .header("X-Emby-Authorization", "$scheme Client=\"ECHO\", Device=\"Android\", DeviceId=\"$id\", Version=\"1.0\"")
                    .post(body.toString().toRequestBody(jsonMime)).build())
                val token = response.text("AccessToken").takeIf { it.length in 1..4096 } ?: throw CloudFailure("accessDenied")
                val userId = response.optJSONObject("User")?.text("Id")?.takeIf(String::isNotBlank)
                    ?: throw CloudFailure("accessDenied")
                Session(mapOf("X-Emby-Token" to token), userId)
            }
        }
        session = next
        next
    }

    private suspend fun fnBrowse(offset: Int, auth: Session): CloudDirectory {
        require(offset % pageSize == 0)
        val page = offset / pageSize + 1
        val response = json(request(address("music/api/v1/track/list", "page" to page.toString(), "size" to pageSize.toString()), auth))
        if (response.optInt("code", -1) !in listOf(0, 200)) throw CloudFailure("serverError")
        val data = response.optJSONObject("data") ?: throw CloudFailure("serverError")
        val list = data.items("list")
        val total = data.optInt("total", -1)
        if (data.optJSONArray("list")?.length() != list.size || total !in 0..1_000_000 ||
            list.size > pageSize || (list.size < pageSize && offset + list.size < total)) throw CloudFailure("serverError")
        val tracks = list.mapNotNull { row ->
            val key = row.text("guid").takeIf(String::isNotBlank) ?: return@mapNotNull null
            val cover = row.text("coverId").ifBlank { row.optJSONObject("album")?.text("coverId").orEmpty() }
            val artists = row.items("artists").map { it.text("name") }.filter(String::isNotBlank).joinToString(", ")
            CloudEntry(key, row.text("title"), false, title = row.text("title"),
                artist = artists, album = row.optJSONObject("album")?.text("name"),
                durationMs = (row.optDouble("duration", 0.0).coerceAtLeast(0.0) * 1000).toLong(), coverKey = cover.ifBlank { null })
        }
        return CloudDirectory(tracks, (offset + pageSize).toString().takeIf { offset + pageSize < total })
    }

    private suspend fun mediaBrowse(folder: String?, offset: Int, auth: Session): CloudDirectory {
        val views = folder == null && auth.userId != null
        val address = root.newBuilder().apply {
            auth.userId?.let { addPathSegment("Users").addPathSegment(it) }
            addPathSegment(if (views) "Views" else "Items")
            if (!views) {
                addQueryParameter("StartIndex", offset.toString())
                addQueryParameter("Limit", pageSize.toString())
                addQueryParameter("SortBy", "SortName")
                addQueryParameter("SortOrder", "Ascending")
                addQueryParameter("Fields", "Artists,Album,RunTimeTicks,CollectionType")
                folder?.let { addQueryParameter("ParentId", it) }
            }
        }.build()
        val data = json(request(address, auth))
        require(data.optJSONArray("Items") != null)
        val rows = data.items("Items")
        val items = rows.mapNotNull { row ->
            val key = row.text("Id").takeIf(String::isNotBlank) ?: return@mapNotNull null
            val name = row.text("Name")
            if (row.optBoolean("IsFolder")) {
                if (folder == null && row.text("Type") == "CollectionFolder" &&
                    row.text("CollectionType").let { it.isNotEmpty() && it != "music" }) return@mapNotNull null
                return@mapNotNull CloudEntry.folder(key, name)
            }
            if (row.text("Type") != "Audio") return@mapNotNull null
            val array = row.optJSONArray("Artists")
            val artists = if (array == null) "" else (0 until array.length()).map(array::optString).joinToString(", ")
            val cover = row.optJSONObject("ImageTags")?.text("Primary").orEmpty()
            CloudEntry(key, name, false, title = name, artist = artists, album = row.text("Album"),
                durationMs = row.optLong("RunTimeTicks").coerceAtLeast(0) / 10_000,
                coverKey = key.takeIf { cover.isNotEmpty() } ?: row.text("AlbumId").ifBlank { null })
        }
        val next = offset + rows.size
        return CloudDirectory(items, next.toString().takeIf { !views && rows.isNotEmpty() &&
            (if (data.has("TotalRecordCount")) next < data.optInt("TotalRecordCount") else rows.size == pageSize) })
    }

    private fun address(path: String, vararg parameters: Pair<String, String>): HttpUrl =
        root.newBuilder().addPathSegments(path).apply { parameters.forEach { (key, value) -> addQueryParameter(key, value) } }.build()

    private fun request(url: HttpUrl, auth: Session) = Request.Builder().url(url)
        .apply { auth.headers.forEach { (key, value) -> header(key, value) } }.build()

    private suspend fun json(request: Request) = cloudDirectoryHttp.readCloud(request) { JSONObject(it.cloudText(8_388_608)) }

    companion object {
        private const val pageSize = 100
        private val jsonMime = "application/json; charset=utf-8".toMediaType()
        val kinds = setOf("jellyfin", "emby", "fnMusic")

        fun origin(raw: String, kind: String): HttpUrl {
            val input = raw.trim()
            val url = (if ("://" in input) input else "http://$input").toHttpUrlOrNull() ?: throw CloudFailure("invalidAddress")
            if (url.username.isNotEmpty() || url.password.isNotEmpty() || url.query != null || url.fragment != null) {
                throw CloudFailure("invalidAddress")
            }
            var path = url.encodedPath.trimEnd('/')
            for (suffix in if (kind == "fnMusic") listOf("/music/api/v1", "/music") else listOf("/web/index.html", "/web")) {
                if (path.endsWith(suffix, ignoreCase = true)) { path = path.dropLast(suffix.length); break }
            }
            return url.newBuilder().encodedPath("$path/").build()
        }

        private fun digest(text: String) = MessageDigest.getInstance("SHA-256")
            .digest(text.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
        private fun JSONObject.text(name: String) = if (isNull(name)) "" else optString(name)
        private fun JSONObject.items(name: String): List<JSONObject> {
            val array = optJSONArray(name) ?: return emptyList()
            return (0 until array.length()).mapNotNull(array::optJSONObject)
        }
    }
}
