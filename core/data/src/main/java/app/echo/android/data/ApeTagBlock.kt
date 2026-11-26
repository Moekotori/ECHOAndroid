package app.echo.android.data

import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

internal data class ApeTagItem(val key: String, val flags: Int, val value: ByteArray) {
    val kind: Int get() = flags ushr 1 and 3
    fun text(): String? = value.takeIf { kind == 0 && it.size <= MaxEmbeddedTextBytes }?.decodeToString()
}

internal data class ApeTagBlock(val version: Int, val length: Int, val legacy: ByteArray?, val items: List<ApeTagItem>)

internal const val ApeTagSizeLimit = MaxEmbeddedTextBytes + MaxEmbeddedArtworkBytes
internal const val ApeTagItemLimit = 1024
private const val HeaderPresent = Int.MIN_VALUE
private const val IsHeader = 0x20000000

/** Read metadata from the file boundary without consuming audio. Invalid tails must never be rewritten. */
internal fun readApeTagBlock(input: InputStream): ApeTagBlock {
    fun tail(size: Int) = readTagTail(input, size, requireSeekable = true)
    fun invalid(): Nothing = throw IOException("Invalid APE tag")
    var footer = tail(32)
    var legacy: ByteArray? = null
    if (footer?.decodeToString(0, 8) != "APETAGEX") {
        val end = tail(160)
        if (end == null) {
            legacy = tail(128)?.takeIf { it.decodeToString(0, 3) == "TAG" }
        } else if (end.decodeToString(32, 35) == "TAG") {
            legacy = end.copyOfRange(32, 160)
            footer = end.copyOfRange(0, 32)
        }
    }
    val suffix = legacy?.size ?: 0
    if (footer == null || footer.decodeToString(0, 8) != "APETAGEX") {
        return ApeTagBlock(2000, 0, legacy, emptyList())
    }
    val version = footer.apeInt(8)
    val length = footer.apeInt(12)
    val count = footer.apeInt(16)
    val flags = footer.apeInt(20)
    if (version !in listOf(1000, 2000) || length !in 32..ApeTagSizeLimit ||
        count !in 0..ApeTagItemLimit || flags and IsHeader != 0) invalid()
    val headerBytes = if (flags and HeaderPresent != 0) 32 else 0
    val bytes = tail(headerBytes + length + suffix) ?: invalid()
    if (headerBytes != 0 && (bytes.decodeToString(0, 8) != "APETAGEX" ||
            bytes.apeInt(8) != version || bytes.apeInt(12) != length || bytes.apeInt(16) != count ||
            bytes.apeInt(20) and IsHeader == 0)) invalid()
    val limit = headerBytes + length - 32
    var offset = headerBytes
    val items = List(count) {
        if (offset > limit - 8) invalid()
        val size = bytes.apeInt(offset)
        val itemFlags = bytes.apeInt(offset + 4)
        offset += 8
        val start = offset
        while (offset < limit && offset - start <= 255 && bytes[offset] != 0.toByte()) offset++
        if (offset >= limit || offset - start !in 1..255 || size !in 0..(limit - offset - 1)) invalid()
        if ((start until offset).any { bytes[it].toInt() !in 0x20..0x7e }) invalid()
        val key = bytes.decodeToString(start, offset)
        offset++
        val value = bytes.copyOfRange(offset, offset + size)
        offset += size
        ApeTagItem(key, itemFlags, value)
    }
    if (offset != limit) invalid()
    return ApeTagBlock(version, headerBytes + length, legacy, items)
}

private fun ByteArray.apeInt(offset: Int): Int =
    ByteBuffer.wrap(this, offset, 4).order(ByteOrder.LITTLE_ENDIAN).int
