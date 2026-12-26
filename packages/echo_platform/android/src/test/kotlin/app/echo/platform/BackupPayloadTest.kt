package app.echo.platform

import app.echo.android.model.backup.EchoBackupAsset
import app.echo.android.model.backup.EchoBackupLyrics
import app.echo.android.model.backup.EchoBackupDocument
import app.echo.android.model.library.EchoSavedTrackClip
import app.echo.android.model.library.EchoTrack
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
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
    @Test fun playlistArtRoundTripsSeparatelyFromGeneralAssets() = runBlocking {
        val styles = JSONArray().put(JSONObject().put("index", 0).put("cover", true).put("folder", "Travel/夜"))
        val encoded = encodeBackupPayload(EchoBackupDocument(), emptyMap(), JSONArray(), playlistAppearance = styles)
        val assets = (0..4).associate { "assets/playlist-$it.jpg" to byteArrayOf(1, 2, it.toByte()) }
        val out = ByteArrayOutputStream()
        writeBackupArchive(out, encoded, assets)
        val restored = readBackupArchive(out.toByteArray().inputStream())
        assertEquals("Travel/夜", decodeBackupPayload(restored.metadata).second
            .getJSONArray("mobilePlaylistAppearance").getJSONObject(0).getString("folder"))
        for ((name, bytes) in assets) assertArrayEquals(bytes, restored.assets[name])
    }

    @Test fun playlistArtRejectsUnsafePaths() {
        for (name in listOf("assets/playlist-../track.jpg", "assets/playlist-0.png", "assets/playlist-0.jpg/other")) {
            val out = ByteArrayOutputStream()
            writeBackupArchive(out, "{}".toByteArray(), mapOf(name to byteArrayOf(1)))
            assertThrows(IllegalArgumentException::class.java) {
                runBlocking { readBackupArchive(out.toByteArray().inputStream()) }
            }
        }
    }

    @Test fun hiddenAndExplicitZeroRatingSurviveTheArchiveAndOldPayloadsStillDecode() {
        val row = JSONObject().put("title", "Demo").put("artist", "Artist").put("album", "Record")
            .put("durationMs", 123000L).put("hidden", true).put("rating", 0)
        val encoded = encodeBackupPayload(EchoBackupDocument(), emptyMap(), JSONArray(),
            choices = JSONArray().put(row))
        val (_, data) = decodeBackupPayload(encoded)
        val choice = decodeTrackChoices(data).single()
        assertEquals(0, choice.rating)
        assertEquals(true, choice.hidden)
        assertEquals("Record", choice.track.album)
        assertEquals(emptyList<TrackChoice>(), decodeTrackChoices(JSONObject()))
        row.put("rating", 6)
        assertThrows(IllegalArgumentException::class.java) {
            decodeTrackChoices(JSONObject().put("mobileTrackChoices", JSONArray().put(row)))
        }
    }

    @Test fun personalDataAndAssetsRoundTripWithTheSameBounds() = runBlocking {
        val track = EchoBackupTrackRef("曲目", "歌手", album = "专辑", durationMs = 100_000)
        val extras = BackupExtras(listOf(BackupRange(track, "副歌 Q7", 12000, 28000)),
            listOf(BackupAlbum("album-1", "专辑", "歌手", 2019)))
        val asset = EchoBackupAsset("background", "assets/background.jpg")
        val document = EchoBackupDocument(lyrics = listOf(EchoBackupLyrics(track, "{}", 230)), assets = listOf(asset))
        val bytes = encodeBackupPayload(document, emptyMap(), JSONArray(), extras.encodeClips(), extras.encodeAlbums())
        val data = byteArrayOf(1, 2, 3, 4)
        val output = ByteArrayOutputStream()
        writeBackupArchive(output, bytes, mapOf(asset.entry to data))
        val archive = readBackupArchive(output.toByteArray().inputStream())
        val (decoded, payload) = decodeBackupPayload(archive.metadata)
        assertEquals(document.lyrics, decoded.lyrics)
        assertEquals(extras, BackupExtras.decode(payload))
        assertArrayEquals(data, archive.assets.getValue(asset.entry))
    }

    @Test fun olderBackupsNeedNoRangesAndMalformedRangesAreRejected() {
        assertEquals(BackupExtras(emptyList(), emptyList()), BackupExtras.decode(JSONObject()))
        val track = EchoBackupTrackRef("track", "artist", durationMs = 6000)
        for ((start, end) in listOf(-1L to 1000L, 3000L to 3100L, 200L to 6500L, 4000L to 2000L)) {
            val extra = BackupExtras(listOf(BackupRange(track, "one", start, end)), emptyList())
            assertThrows(IllegalArgumentException::class.java) {
                BackupExtras.decode(JSONObject().put("mobileClips", extra.encodeClips()))
            }
        }
    }

    @Test fun aClipSearchUsesCurrentTrackAndRetainsBothEndpoints() {
        val track = EchoTrack(id = "cue:2", uri = "content://audio/1", title = "Rain", artist = "Rae", durationMs = 40000)
        val clip = EchoSavedTrackClip("123", track.id, "副歌 Q7", 12000, 28000)
        for (term in listOf("副歌", "q7", "RAIN", "rae")) {
            val match = requireNotNull(clipMoment(clip, track, term))
            assertEquals("ab:123", match.id)
            assertEquals(12000L, match.startMs)
            assertEquals(28000L, match.endMs)
        }
        assertNull(clipMoment(clip, track, "not found"))
        assertNull(clipMoment(clip, track.copy(id = "cue:1"), "Q7"))
        assertNull(clipMoment(clip, track.copy(durationMs = 27000), "Q7"))
    }

    @Test fun decimalPreferencesCanCrossTheFlutterChannel() {
        val payload = encodeBackupPayload(EchoBackupDocument(), mapOf(
            "trackFadeSeconds" to 1.5, "bgVeil" to 0.25, "dspCrossfeed" to 0.3,
            "wordHighlight" to true, "shuffleRecentCount" to 25, "language" to "zh",
        ), JSONArray())
        val settings = decodeBackupPayload(payload).second.getJSONObject("mobileSettings")
        val values = settings.keys().asSequence().associateWith { backupSettingValue(settings.opt(it)) }
        assertEquals(1.5, values["trackFadeSeconds"])
        assertEquals(0.25, values["bgVeil"])
        assertEquals(0.3, values["dspCrossfeed"])
        assertEquals(true, values["wordHighlight"])
        assertEquals(25, values["shuffleRecentCount"])
        assertEquals("zh", values["language"])
        assertEquals(1.5, backupSettingValue(java.math.BigDecimal("1.5")))
        assertEquals(null, backupSettingValue(java.math.BigDecimal("1e400")))
        assertEquals(null, backupSettingValue(JSONArray()))
    }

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
