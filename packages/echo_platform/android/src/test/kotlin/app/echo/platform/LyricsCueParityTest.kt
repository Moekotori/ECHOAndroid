package app.echo.platform

import app.echo.android.connect.EchoLinkCastPlan
import app.echo.android.connect.EchoLinkCastSourceTrack
import app.echo.android.connect.EchoPhoneLyrics
import app.echo.android.connect.phoneLyricsReply
import app.echo.android.lyrics.EchoLyricsParser
import app.echo.android.lyrics.LyricsClipPolicy
import app.echo.android.lyrics.LyricsSidecarDiscovery
import app.echo.android.lyrics.LyricsSidecarNames
import app.echo.android.model.library.CueClipRangeUs
import app.echo.android.model.library.CueSheetPolicy
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class LyricsCueParityTest {
    @Test fun clippedCompanionsUseTheSameOriginWithoutLeakingThePreviousRow() {
        fun clip(suffix: String) = requireNotNull(LyricsClipPolicy.sidecar(
            EchoLyricsParser.parse("[00:01]A\n[00:05]B", "Disc$suffix.lrc"), "Disc.tak", 4013, 9500))
        for (suffix in listOf("", ".t", ".r", ".zh", ".en")) {
            val row = clip(suffix).lines.single()
            assertEquals("B", row.text)
            assertEquals(987L, row.startMs)
        }
        val paths = LyricsSidecarDiscovery.discover(LyricsSidecarNames.candidates("Disc.tak", "B", true),
            listOf("Disc.awlrc", "Disc.zh.lrc", "Disc.en.lrc", "Disc.r.lrc", "Disc.itt", "Disc.lyrics.json"))
        assertTrue(paths.map { it.primary }.containsAll(listOf("Disc.awlrc", "Disc.itt", "Disc.lyrics.json")))
        assertTrue(paths.first().translations.keys.containsAll(listOf("en", "zh")))
        assertEquals("Disc.r.lrc", paths.first().romanization)
    }

    @Test fun sourceChoiceKeepsPreferredTextAndUpgradesMatchingWords() = runBlocking {
        val embedded = EchoLyricsParser.parse("[00:01]AB")
        val words = EchoLyricsParser.parse("[4]A(1000,250)B(1250,250)", "D.lys")
        val other = EchoLyricsParser.parse("[4]X(1000,250)Y(1250,250)", "D.lys")
        assertEquals(words, chooseLocalLyrics(embedded, true, listOf("D.lys")) { words }?.first)
        assertEquals(embedded, chooseLocalLyrics(embedded, true, listOf("D.lys")) { other }?.first)
        assertEquals(other, chooseLocalLyrics(embedded, false, listOf("D.lys")) { other }?.first)
    }

    @Test fun extraTimingFormats() {
        for ((ext, text) in mapOf(
            "lys" to "[4]A(1000,250)B(1250,250)",
            "ksc" to "karaoke.add('00:01.000','00:01.500','[A]B','250,250');",
            "lyl" to "[1000,1500]AB",
            "mpl2" to "[10][15]/AB",
            "bcc" to """{"body":[{"from":1,"to":1.5,"content":"AB"}]}""",
            "json3" to """{"events":[{"tStartMs":1000,"dDurationMs":500,"segs":[{"utf8":"A"},{"tOffsetMs":250,"utf8":"B"}]}]}""",
            "ytt" to """<timedtext><body><p t="1000" d="500"><s>A</s><s t="250">B</s></p></body></timedtext>""",
            "srv1" to """<transcript><text start="1" dur="0.5">AB</text></transcript>""",
        )) {
            val line = EchoLyricsParser.parse(text, "D.$ext").lines.single()
            assertEquals(ext, "AB", line.text)
            assertEquals(ext, 1000L, line.startMs)
            assertEquals(ext, 1500L, line.endMs)
        }
    }

    @Test fun desktopOffsetAndVocalLayersSurviveSharing() {
        val doc = EchoLyricsParser.parse("""{"schema":"echo.lyrics","version":1,"offsetMs":300,"lines":[
            {"timeMs":1000,"text":"AB","kana":"ka","agentId":"v1","romanization":"ab",
            "words":[{"startMs":1000,"text":"AB"}],"romanizationWords":[{"startMs":1100,"text":"ab"}],
            "alternateTexts":[{"role":"translation","language":"en","text":"EN"}],
            "backgroundVocals":[{"timeMs":1300,"text":"BG"}]}]}""", "D.lyrics.json")
        val body = phoneLyricsReply(EchoPhoneLyrics("D", "", null, 5000, doc, 50)).body
        val lyrics = JSONObject(body).getJSONObject("lyrics")
        val lead = lyrics.getJSONArray("lines").getJSONObject(0)
        assertEquals(0L, lyrics.getLong("offsetMs"))
        assertEquals(750L, lead.getLong("timeMs"))
        assertEquals(750L, lead.getJSONArray("words").getJSONObject(0).getLong("startMs"))
        assertEquals(850L, lead.getJSONArray("romanizationWords").getJSONObject(0).getLong("startMs"))
        assertEquals("ka", lead.getString("kana"))
        assertEquals("v1", lead.getString("agentId"))
        assertEquals("en", lead.getJSONArray("alternateTexts").getJSONObject(0).getString("language"))
        assertEquals("BG", lead.getJSONArray("backgroundVocals").getJSONObject(0).getString("text"))
    }

    @Test fun explicitBindingOnlyReassignsASingleAudioImage() {
        val text = "FILE \"old.flac\" WAVE\n TRACK 01 AUDIO\n INDEX 01 00:00:00\n"
        val one = requireNotNull(CueAssociations.assign(text.toByteArray(), "New.tak"))
        assertEquals("New.tak", one.tracks.single().fileName)
        val two = text + "FILE \"other.flac\" WAVE\n TRACK 02 AUDIO\n INDEX 01 00:00:00\n"
        assertNull(CueAssociations.assign(two.toByteArray(), "New.tak"))
    }

    @Test fun remoteIdentityAndLocalCastDoNotFallBackToAlbumBytes() {
        val uri = CueSheetPolicy.contentUri("content://disc/D.tak", 2, CueClipRangeUs(4013333, 9500000))
        val key = checkNotNull(CloudCueKey.parse(CloudCueKey.encode("dir|D.tak", uri)))
        assertEquals("dir|D.tak", key.source)
        assertEquals(4013L, key.startMs)
        val track = EchoLinkCastSourceTrack("saf:D#cue:2", uri, "B", "Artist", clipStartMs = 4013, clipEndMs = 9500)
        val plan = LanCastQueue(listOf(track), 1000, { true }, {}).plan
        assertTrue(plan is EchoLinkCastPlan.LocalHttp)
        val publication = track.castPublication("192.168.0.2")
        assertEquals("audio/wav", publication.mimeType)
        assertEquals(uri, publication.uri)
    }
}
