package app.echo.platform

import android.net.Uri
import app.echo.android.data.LocalAudioFileTypes
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal class CloudFailure(val code: String) : IOException(code)

internal class CloudEntry(
    val key: String,
    val name: String,
    val folder: Boolean,
    val mime: String? = null,
    private val title: String = name.substringBeforeLast('.', name),
    private val artist: String? = null,
    private val album: String? = null,
    private val durationMs: Long = 0,
    private val coverKey: String? = null,
    val companionFile: Boolean = false,
) {
    fun toChannel(sourceId: String): Map<String, Any?> = mapOf(
        "key" to key, "name" to name, "folder" to folder, "mime" to mime,
        "id" to if (folder) null else cloudTrackId(sourceId, key),
        "title" to title, "artist" to artist, "album" to album, "durationMs" to durationMs, "coverKey" to coverKey,
    )

    companion object {
        fun folder(key: String, name: String) = CloudEntry(key, name, true)

        fun sibling(key: String, name: String, mime: String?): CloudEntry? =
            if (LocalAudioFileTypes.isCueSheet(name, mime) ||
                app.echo.android.lyrics.EchoLyricsParser.fileExtensions.any { name.endsWith(it, true) })
                CloudEntry(key, name, false, mime, companionFile = true)
            else audio(key, name, mime)

        fun audio(key: String, name: String, mime: String?): CloudEntry? =
            if (LocalAudioFileTypes.isSupported(name, mime)) {
                CloudEntry(key, name, false, LocalAudioFileTypes.resolvedMimeType(name, mime))
            } else null
    }
}

internal class CloudDirectory(val entries: List<CloudEntry>, val next: String? = null,
    val siblings: List<CloudEntry> = emptyList()) {
    fun toChannel(sourceId: String) = mapOf("entries" to entries.map { it.toChannel(sourceId) }, "next" to next)
}

internal class CloudStream(
    val url: HttpUrl,
    val authorization: String? = null,
    val headers: Map<String, String> = emptyMap(),
)

internal fun cloudTrackId(sourceId: String, key: String): String {
    val cue = CloudCueKey.parse(key)
    val digest = MessageDigest.getInstance("SHA-256").digest((cue?.source ?: key).toByteArray())
    val encoded = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
    return "cloud:$sourceId:$encoded" + (cue?.let { "#cue:${it.number}" } ?: "")
}

internal fun cloudArtworkUri(source: String, key: String): String = Uri.Builder().scheme("echo-cloud")
    .authority("artwork").appendPath(source).appendPath(key).build().toString()

internal fun cloudArtworkResource(raw: String?): Map<String, String>? {
    val uri = raw?.let(Uri::parse) ?: return null
    val parts = uri.pathSegments
    if (uri.scheme != "echo-cloud" || uri.authority != "artwork" || parts.size != 2) return null
    return mapOf("sourceId" to parts[0], "key" to parts[1])
}

internal fun cloudMediaUri(sourceId: String, key: String): String =
    Uri.Builder().scheme("echo-cloud").authority("track").appendPath(sourceId).appendPath(key).build().toString()

internal val cloudDirectoryHttp = OkHttpClient.Builder()
    .followRedirects(false)
    .followSslRedirects(false)
    .connectTimeout(8, TimeUnit.SECONDS)
    .callTimeout(20, TimeUnit.SECONDS)
    .build()

internal suspend fun <T> OkHttpClient.readCloud(request: Request, read: (Response) -> T): T =
    suspendCancellableCoroutine { continuation ->
        val call = newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(CloudFailure("network"))

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (continuation.isActive) continuation.resumeWith(runCatching { read(it) })
                }
            }
        })
    }

internal fun Response.cloudText(maxBytes: Long = 4_194_304): String {
    when (code) {
        401, 403 -> throw CloudFailure("accessDenied")
        404 -> throw CloudFailure("folderMissing")
        429 -> throw CloudFailure("rateLimited")
    }
    if (!isSuccessful) throw CloudFailure("serverError")
    val source = body?.source() ?: throw CloudFailure("serverError")
    if (source.request(maxBytes + 1)) throw CloudFailure("directoryTooLarge")
    return source.readUtf8()
}
