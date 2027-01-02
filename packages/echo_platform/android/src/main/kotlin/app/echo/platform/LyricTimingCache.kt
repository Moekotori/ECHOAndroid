package app.echo.platform

import android.content.Context
import android.util.AtomicFile
import app.echo.android.data.LibraryTrackEntity
import moe.ouom.neriplayer.lyrics.align.AlignedLyricLine
import moe.ouom.neriplayer.lyrics.align.LyricAlignment
import moe.ouom.neriplayer.lyrics.align.LyricEntry
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest

/** Accessed only under the analysis lock. Never store lyrics, a URI or decoded audio on disk. */
internal class LyricTimingCache(context: Context) {
    private val directory = File(context.cacheDir, "lyric-timing")
    private val misses = linkedSetOf<String>()

    // Bump when the model, readout rules, or binary format change.
    fun audioKey(row: LibraryTrackEntity): String = digest(sequenceOf(
        "nla-v3-echo-2", row.id, row.contentUri, row.durationMs.toString(), row.sizeBytes.toString(),
        row.dateModifiedSeconds.toString(), row.fingerprint.orEmpty(),
    ))

    fun key(audio: String, lines: List<LyricEntry>) = digest(sequence {
        yield(audio)
        for (line in lines) {
            yield(line.text)
            yield(line.startTimeMs.toString())
        }
    })

    private fun digest(fields: Sequence<String>): String {
        val sha = MessageDigest.getInstance("SHA-256")
        for (text in fields) {
            val bytes = text.toByteArray()
            sha.update(bytes.size.toString().toByteArray())
            sha.update(':'.code.toByte())
            sha.update(bytes)
        }
        return sha.digest().joinToString("") { "%02x".format(it) }
    }

    fun unmatched(key: String) = key in misses

    fun rememberMiss(key: String) {
        misses.add(key)
        if (misses.size > 256) misses.remove(misses.first())
    }

    private fun files() = directory.listFiles()?.filter { it.isFile }.orEmpty()
    fun bytes() = files().sumOf { it.length() }

    fun clear() {
        misses.clear()
        files().forEach { if (!it.delete() && it.exists()) throw IOException("Could not remove timing cache") }
    }

    fun read(key: String, entries: List<LyricEntry>): LyricAlignment? {
        val file = File(directory, key)
        if (!file.isFile) return null
        return try {
            require(file.length() in 1..512L * 1024)
            DataInputStream(file.inputStream().buffered()).use { input ->
                val timed = input.readBoolean()
                val shift = input.readInt().takeUnless { it == Int.MIN_VALUE }
                val count = input.readInt().also { require(it in 1..entries.size) }
                var remaining = 10000
                var previous = -1
                val lines = List(count) {
                    val index = input.readInt().also { require(it in (previous + 1)..entries.lastIndex) }
                    previous = index
                    val size = input.readInt().also { require(it in 1..minOf(remaining, entries[index].text.length)) }
                    remaining -= size
                    val trusted = input.readBoolean()
                    val ends = IntArray(size) { input.readInt() }
                    require(ends.last() == entries[index].text.length)
                    val starts = IntArray(size) { input.readInt() }
                    val stops = IntArray(size) { input.readInt() }
                    AlignedLyricLine(index, ends, starts, stops, trusted)
                }
                require(input.read() == -1)
                file.setLastModified(System.currentTimeMillis())
                LyricAlignment(lines, shift, timed).also { require(it.usable) }
            }
        } catch (_: Exception) {
            file.delete()
            null
        }
    }

    fun write(key: String, value: LyricAlignment) {
        // If Android reclaims cache storage the in-flight result is still valid.
        try {
            if (!directory.isDirectory && !directory.mkdirs()) return
            val target = AtomicFile(File(directory, key))
            val raw = target.startWrite()
            try {
                val out = DataOutputStream(raw.buffered())
                out.writeBoolean(value.timed)
                out.writeInt(value.offsetMs ?: Int.MIN_VALUE)
                out.writeInt(value.lines.size)
                for (line in value.lines) {
                    out.writeInt(line.entryIndex)
                    out.writeInt(line.unitEnds.size)
                    out.writeBoolean(line.trusted)
                    line.unitEnds.forEach(out::writeInt)
                    line.startMs.forEach(out::writeInt)
                    line.endMs.forEach(out::writeInt)
                }
                out.flush()
                target.finishWrite(raw)
            } catch (error: Exception) {
                target.failWrite(raw)
                throw error
            }
            var bytes = 0L
            files().sortedByDescending { it.lastModified() }.forEachIndexed { i, file ->
                bytes += file.length()
                if (i >= 512 || bytes > 24L * 1024 * 1024) file.delete()
            }
        } catch (_: IOException) {
            // Optional cache.
        }
    }
}
