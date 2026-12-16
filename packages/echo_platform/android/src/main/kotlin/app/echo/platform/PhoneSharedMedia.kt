package app.echo.platform

import android.content.ContentResolver
import android.net.Uri
import android.os.ParcelFileDescriptor
import app.echo.android.connect.EchoLinkCastBody
import app.echo.android.connect.EchoLinkCastBodyFactory
import app.echo.android.connect.EchoLinkCastPolicy

/** Only previously indexed local media reaches this factory. Keep original bytes and seek by offset. */
internal class PhoneSharedMedia(private val resolver: ContentResolver) : EchoLinkCastBodyFactory {
    override fun open(uri: String, startByte: Long): EchoLinkCastBody? {
        val address = Uri.parse(uri)
        if (address.scheme !in localSchemes || startByte < 0L) return null
        val asset = runCatching { resolver.openAssetFileDescriptor(address, "r") }.getOrNull() ?: return null
        val input = ParcelFileDescriptor.AutoCloseInputStream(asset.parcelFileDescriptor)
        return try {
            val length = asset.declaredLength.takeIf { it > 0L }
                ?: (input.channel.size() - asset.startOffset).takeIf { it > 0L }
                ?: error("Unknown media length")
            // A seek also checks that this provider returned a regular, seekable file.
            input.channel.position(Math.addExact(asset.startOffset, minOf(startByte, length)))
            EchoLinkCastBody(input, length, EchoLinkCastPolicy.mimeTypeForUri(uri))
        } catch (_: Exception) {
            runCatching { input.close() }
            null
        }
    }

    private companion object {
        val localSchemes = setOf(ContentResolver.SCHEME_CONTENT, ContentResolver.SCHEME_FILE)
    }
}
