package app.echo.platform

import android.content.Context
import app.echo.android.connect.EchoLinkCastBody
import app.echo.android.connect.EchoLinkCastBodyFactory
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.playback.EchoRemotePlaybackAuthRegistry
import java.io.FilterInputStream
import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient
import okhttp3.Request

/** Authorize HTTP playback on the phone, which exposes only an opaque LAN stream URL. */
internal class LanCastMedia(context: Context) : EchoLinkCastBodyFactory {
    private val local = PhoneSharedMedia(context.contentResolver, context, cast = true)
    private val http = OkHttpClient.Builder()
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()

    override fun open(uri: String, startByte: Long): EchoLinkCastBody? {
        if (!EchoLinkCastPolicy.isRemoteHttpUri(uri)) return local.open(uri, startByte)
        val signed = EchoRemotePlaybackAuthRegistry.playbackRequest(uri)
        val response = runCatching {
            val request = Request.Builder().url(signed.url).apply {
                signed.headers.forEach { (name, value) -> header(name, value) }
                if (startByte > 0L) header("Range", "bytes=$startByte-")
            }
            http.newCall(request.build()).execute()
        }.getOrNull() ?: return null
        val body = response.body
        if (body == null || (response.code != 206 && (response.code != 200 || startByte != 0L))) {
            response.close()
            return null
        }
        val total = EchoLinkCastPolicy.contentRangeTotal(response.header("Content-Range"))
            ?: body.contentLength().takeIf { response.code == 200 && it >= 0 }
        val input = object : FilterInputStream(body.byteStream()) {
            override fun close() = response.close()
        }
        val mime = response.header("Content-Type")?.substringBefore(';')?.trim()
            ?: EchoLinkCastPolicy.mimeTypeForUri(uri)
        return EchoLinkCastBody(input, total, mime)
    }
}
