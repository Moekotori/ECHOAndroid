package app.echo.platform

import android.content.ContextWrapper
import android.net.Uri
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.data.LibraryTrackEntity
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Opt-in offline fixture. No network or access to the user's music library. See MAP.md. */
class LyricAlignmentTest {
    @Test fun importChecksAllFilesBeforeReplacingModels() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        assumeTrue(LyricAlignmentModels.status(app) == "ready")
        val source = File(app.noBackupFilesDir, "lyrics/nla-v3")
        val root = File(app.cacheDir, "import-${UUID.randomUUID()}").apply { mkdirs() }
        val isolated = object : ContextWrapper(app) {
            override fun getNoBackupFilesDir() = root
        }
        val zip = File(root, "fixture.zip")
        fun create(corrupt: Boolean) {
            ZipOutputStream(zip.outputStream().buffered()).use { stream ->
                stream.setLevel(0)
                for (name in listOf("nla-t-v3.pte", "nla-c-v3.pte", "nla-pron-v3.bin")) {
                    stream.putNextEntry(ZipEntry("weights/$name"))
                    File(source, name).inputStream().use { input ->
                        if (corrupt && name == "nla-pron-v3.bin") stream.write(input.read() xor 1)
                        input.copyTo(stream)
                    }
                    stream.closeEntry()
                }
            }
        }
        try {
            create(false)
            LyricAlignmentModels.install(isolated, Uri.fromFile(zip))
            assertTrue(LyricAlignmentModels.status(isolated) == "ready")
            create(true)
            assertTrue(runCatching { LyricAlignmentModels.install(isolated, Uri.fromFile(zip)) }.isFailure)
            assertTrue(LyricAlignmentModels.status(isolated) == "ready")
            assertTrue(File(root, "lyrics/nla-v3").listFiles().orEmpty().none { it.name.endsWith(".part") })
            LyricAlignmentModels.remove(isolated)
            assertTrue(LyricAlignmentModels.status(isolated) == "download")
        } finally {
            root.deleteRecursively()
        }
        Unit
    }

    @Test fun alignSpeechFixture() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val audio = File(context.filesDir, "test.mp3")
        assumeTrue(audio.isFile && LyricAlignmentModels.status(context) == "ready")
        val row = LibraryTrackEntity(
            id = "fixture", contentUri = Uri.fromFile(audio).toString(), title = "Speech",
            artist = "", album = null, albumArtist = null, artworkUri = null,
            durationMs = 12000, trackNumber = null, discNumber = null, year = null,
            mimeType = "audio/mpeg", sizeBytes = audio.length(), dateModifiedSeconds = 0,
        )
        val lines = listOf("The sky is blue today", "The sun is shining bright",
            "The stars come out at night", "I see the moon above")
        LyricAlignmentEngine.manage(context, "clear")
        val aligned = LyricAlignmentEngine.generate(context, row,
            lines.map { mapOf("text" to it, "start" to -1) }, "smoke", false)
        assertTrue(aligned.isNotEmpty())
        val same = lines.map { mapOf("text" to it, "start" to -1) }
        val changed = lines.map { mapOf("text" to it, "start" to 100) }
        val scores = LyricAlignmentEngine.compare(context,row,listOf(same,changed), "compare",false,true)
        assertTrue(scores.size == 2 && scores[0].cached && !scores[1].cached)
        assertTrue(scores.first().timings().size == aligned.size)
        assertTrue((LyricAlignmentEngine.manage(context,"status")["cacheBytes"] as Long)>0L)
        assertTrue((LyricAlignmentEngine.manage(context,"clear")["cacheBytes"] as Long)==0L)
        for (result in aligned) {
            val index = result.getValue("index") as Int
            val ends = result.getValue("ends") as IntArray
            val starts = result.getValue("startsMs") as IntArray
            assertTrue(ends.last() == lines[index].length && starts.size == ends.size)
            assertTrue(starts.first() >= 0 && starts.asList().zipWithNext().all { (a,b) -> a <= b })
        }
    }
}
