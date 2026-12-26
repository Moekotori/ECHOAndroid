package app.echo.platform

import app.echo.android.data.parseWebDavEntries
import java.nio.charset.StandardCharsets
import okhttp3.Credentials
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

internal class CloudWebDav(val root: HttpUrl, username: String, password: String) {
    private val authorization = username.takeIf { it.isNotEmpty() }?.let {
        Credentials.basic(it, password, StandardCharsets.UTF_8)
    }

    suspend fun browse(key: String?, cursor: String?): CloudDirectory {
        val folder = if (key == null) root else directory(address(key))
        val offset = cursor?.toIntOrNull() ?: 0
        require(offset >= 0 && (cursor == null || cursor == offset.toString()))
        val siblings = children(folder)
        val entries = siblings.filterNot { it.companionFile }
        val page = entries.drop(offset).take(100)
        val next = (offset + page.size).takeIf { page.isNotEmpty() && it < entries.size }
        return CloudDirectory(page, next?.toString(), siblings)
    }

    fun stream(key: String) = CloudStream(address(key), authorization)

    private fun address(key: String): HttpUrl {
        require(key.length in 1..8192 && key.startsWith('/'))
        val url = root.newBuilder().encodedPath(key).build()
        require(contains(root, url) && url.pathSegments.none { '/' in it || '\\' in it || '\u0000' in it })
        return url
    }

    private suspend fun children(folder: HttpUrl): List<CloudEntry> {
        var url = folder
        repeat(5) {
            val request = Request.Builder().url(url).header("Depth", "1")
                .apply { authorization?.let { header("Authorization", it) } }
                .method("PROPFIND", body).build()
            val (location, xml) = cloudDirectoryHttp.readCloud(request) { response ->
                if (response.isRedirect) {
                    (response.header("Location") ?: throw CloudFailure("serverError")) to null
                } else {
                    if (response.isSuccessful && response.code != 207) throw CloudFailure("notWebDav")
                    null to response.cloudText()
                }
            }
            if (xml != null) return parse(url, xml)
            val redirected = location?.let(url::resolve) ?: throw CloudFailure("serverError")
            if (!contains(root, redirected)) throw CloudFailure("serverError")
            url = directory(redirected)
        }
        throw CloudFailure("serverError")
    }

    private fun parse(folder: HttpUrl, xml: String): List<CloudEntry> {
        if (xml.contains("<!DOCTYPE", ignoreCase = true) ||
            !Regex("(?i)<(?:[\\w.-]+:)?multistatus(?:\\s|/?>)").containsMatchIn(xml)
        ) throw CloudFailure("notWebDav")
        val base = folder.pathSegments.dropLast(1)
        val entries = parseWebDavEntries(folder.toUri(), xml)
        if (entries.size > 20_000) throw CloudFailure("directoryTooLarge")
        val children = entries.mapNotNull { entry ->
            val url = entry.href.toString().toHttpUrlOrNull() ?: return@mapNotNull null
            if (!contains(folder, url)) return@mapNotNull null
            val parts = url.pathSegments.dropLastWhile(String::isEmpty)
            if (parts.size != base.size + 1) return@mapNotNull null
            val name = parts.last()
            if (name.isBlank() || '/' in name || '\\' in name || '\u0000' in name) return@mapNotNull null
            if (entry.isDirectory) CloudEntry.folder(url.encodedPath, name)
            else CloudEntry.sibling(url.encodedPath, name, entry.contentType)
        }.distinctBy { it.key.trimEnd('/') }
        return children.sortedWith(compareBy({ !it.folder }, { it.name.lowercase() }))
    }

    companion object {
        fun root(address: String, alist: Boolean): HttpUrl {
            val url = address.trim().toHttpUrlOrNull() ?: throw CloudFailure("invalidAddress")
            if (url.username.isNotEmpty() || url.password.isNotEmpty() || url.query != null || url.fragment != null ||
                url.pathSegments.any { '/' in it || '\\' in it || '\u0000' in it }
            ) throw CloudFailure("invalidAddress")
            val path = url.encodedPath.trimEnd('/')
            val dav = if (alist && "dav" !in url.pathSegments) "$path/dav" else path
            return url.newBuilder().encodedPath("$dav/").build()
        }

        private fun directory(url: HttpUrl) = url.newBuilder().encodedPath(url.encodedPath.trimEnd('/') + "/").build()

        private fun contains(root: HttpUrl, url: HttpUrl): Boolean {
            if (root.scheme != url.scheme || root.host != url.host || root.port != url.port ||
                url.username.isNotEmpty() || url.password.isNotEmpty() || url.query != null || url.fragment != null
            ) return false
            val prefix = root.pathSegments.dropLast(1)
            return url.pathSegments.take(prefix.size) == prefix
        }

        private val body = """
            <D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/><D:getcontenttype/></D:prop></D:propfind>
        """.trimIndent().toRequestBody("application/xml; charset=utf-8".toMediaType())
    }
}
