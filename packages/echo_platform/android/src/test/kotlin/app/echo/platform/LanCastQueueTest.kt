package app.echo.platform

import app.echo.android.connect.EchoLinkCastBlockReason
import app.echo.android.connect.EchoLinkCastPlan
import app.echo.android.connect.EchoLinkCastSourceTrack
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

class LanCastQueueTest {
    @Test fun keepsAtMostFiftyOccurrencesFromTheCurrentTrack() {
        val tracks = List(52) { entry("track-$it") }.toMutableList()
        tracks[1] = tracks[0]
        val queue = queue(tracks)
        val plan = queue.plan as EchoLinkCastPlan.LocalHttp
        assertEquals(tracks.take(50), plan.tracks)
        assertEquals(0, plan.startIndex)
        assertEquals(25_000L, queue.positionMs)
    }

    @Test fun acceptsHttpTracksAndStopsAtAnUnsupportedSource() {
        val radio = entry("radio", "https://audio.example/stream.mp3")
        val unsupported = entry("cloud", "custom://audio/item")
        val plan = queue(listOf(radio, unsupported, entry("next"))).plan as EchoLinkCastPlan.LocalHttp
        assertEquals(listOf(radio), plan.tracks)
    }

    @Test fun reportsClippedTracksAndPublishesLocalArtworkWithASeparateToken() {
        val track = entry("cue").copy(artworkUri = "content://audio/cover/1")
        val plan = queue(listOf(track, track.copy(clipEndMs = 1_000))).plan
        assertEquals(EchoLinkCastPlan.Blocked(EchoLinkCastBlockReason.ClippedTrack), plan)
        val publication = track.castPublication("192.168.1.2")
        assertEquals("192.168.1.2", publication.peerHost)
        assertNotNull(publication.artworkToken)
        assertNotEquals(publication.token, publication.artworkToken)
    }

    private fun queue(tracks: List<EchoLinkCastSourceTrack>) = LanCastQueue(tracks, 25_000L, { true }, {})

    private fun entry(id: String, uri: String = "content://audio/local/$id") =
        EchoLinkCastSourceTrack(id, uri, "Title", "Artist")
}
