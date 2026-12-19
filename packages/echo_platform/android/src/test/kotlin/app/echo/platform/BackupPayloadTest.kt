package app.echo.platform

import app.echo.android.model.backup.EchoBackupDocument
import app.echo.android.model.backup.EchoBackupTrackRef
import java.io.ByteArrayOutputStream
import java.io.FilterInputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Test

class BackupPayloadTest {
    @Test fun exportedJsonAndLegacyArchiveSurviveSequentialReads() = runBlocking {
        val favorite = EchoBackupTrackRef("曲目", "歌手", durationMs = 1000)
        val document = EchoBackupDocument(favorites = listOf(favorite))
        val json = encodeBackupPayload(document, mapOf("wordHighlight" to true, "linkSavedDevices" to "[]"), JSONArray())
        val archive = ByteArrayOutputStream().also { buffer ->
            ZipOutputStream(buffer).use {
                it.putNextEntry(ZipEntry("metadata.json"))
                it.write(json)
            }
        }.toByteArray()
        for (bytes in listOf(json, "\uFEFF".toByteArray() + json, archive)) {
            val pipe = object : FilterInputStream(bytes.inputStream()) {
                override fun markSupported() = false
                override fun reset() = error("Cannot seek")
            }
            val (decoded, payload) = decodeBackupPayload(pipe.use { readBackupPayload(it) })
            assertEquals(document.favorites, decoded.favorites)
            val settings = payload.getJSONObject("mobileSettings")
            assertEquals(true, settings.getBoolean("wordHighlight"))
            assertEquals(false, settings.has("linkSavedDevices"))
        }
    }
}
