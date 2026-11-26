package app.echo.android.connect

import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.connect.EchoRemoteMessage
import app.echo.android.model.connect.EchoRemotePlaybackQueue
import app.echo.android.model.connect.EchoRemotePlaybackSnapshot
import app.echo.android.model.connect.EchoRemoteTrack
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal data class EchoLinkEventTicket(
    val ticket: String,
    val eventsUrl: HttpUrl,
)

internal fun interface EchoLinkEventSubscription {
    fun cancel()
}

internal fun parseEchoLinkEventData(
    raw: String,
    endpoint: EchoRemoteEndpoint,
): EchoRemoteMessage.StatusSnapshot? {
    val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
    val snapshotJson = json.optJSONObject("snapshot")
        ?: json.optJSONObject("playback")
        ?: json
    val playbackJson = snapshotJson.optJSONObject("playback") ?: snapshotJson
    return EchoRemoteMessage.StatusSnapshot(
        payload = playbackJson.toPlaybackSnapshot(endpoint),
        // V2 includes a queue summary without rows. Only explicit rows replace the preview.
        queueIncluded = playbackJson.optJSONObject("queue")?.let {
            it.has("items") || it.has("tracks")
        } == true || playbackJson.has("queue") && playbackJson.isNull("queue"),
        trackArtworkIncluded = playbackJson.optJSONObject("track")?.hasEchoLinkArtwork() ?: true,
        volumeControlIncluded = playbackJson.has("volumeControlEnabled"),
        outputIncluded = playbackJson.has("outputMode") || playbackJson.has("output"),
        playbackOrderIncluded = playbackJson.has("playbackOrder"),
        queueTotalIncluded = playbackJson.optJSONObject("queue")?.let { it.has("total") || it.has("totalCount") } == true,
    )
}

internal fun JSONObject.toPlaybackSnapshot(endpoint: EchoRemoteEndpoint): EchoRemotePlaybackSnapshot =
    EchoRemotePlaybackSnapshot(
        state = optText("state").toPlaybackState(),
        track = optJSONObject("track")?.toRemoteTrack(endpoint),
        positionMs = optLong("positionMs", 0L).coerceAtLeast(0L),
        durationMs = optDurationMs(),
        volume = optDouble("volume", 1.0).toFloat().coerceIn(0f, 1f),
        outputMode = optText("outputMode") ?: optJSONObject("output")?.optText("mode")
            ?: if (opt("output") is String) optText("output") ?: "PC ECHO" else "PC ECHO",
        updatedAtEpochMs = optLong("updatedAtEpochMs", 0L).takeIf { it > 0L }
            ?: optText("observedAt")?.let { runCatching { java.time.Instant.parse(it).toEpochMilli() }.getOrNull() }
            ?: 0L,
        queue = optJSONObject("queue")?.toRemoteQueue(endpoint) ?: EchoRemotePlaybackQueue(
            revision = optLong("queueRevision", -1).takeIf { it >= 0 },
            currentQueueId = optText("currentQueueId")),
        volumeControlEnabled = optBoolean("volumeControlEnabled", true),
        volumeLockedReason = optText("volumeLockedReason"),
        playbackOrder = app.echo.android.model.connect.EchoRemotePlaybackOrder.fromWireValue(optText("playbackOrder")),
        supportsAtomicPhoneQueue = optBoolean("supportsAtomicPhoneQueue", false),
        queueIdentityAvailable = has("currentQueueId") || optJSONObject("queue")?.has("currentQueueId") == true,
        playbackId = optText("playbackId"),
        playbackRate = optDouble("playbackRate", 1.0).takeIf { it in 0.5..2.0 }?.toFloat() ?: 1f,
        playlistRevision = optLong("playlistRevision", -1).takeIf { it >= 0 },
        playbackEpoch = optText("epoch")?.replace("-", "")
            ?: optText("playbackId")?.substringBefore(':', missingDelimiterValue = "")?.takeIf(String::isNotEmpty),
    )

internal fun JSONObject?.toRemoteQueue(endpoint: EchoRemoteEndpoint): EchoRemotePlaybackQueue {
    if (this == null) return EchoRemotePlaybackQueue()
    val itemsJson = optJSONArray("items") ?: optJSONArray("tracks") ?: JSONArray()
    val items = buildList {
        for (index in 0 until itemsJson.length()) {
            itemsJson.optJSONObject(index)?.toRemoteTrack(endpoint)?.let(::add)
        }
    }
    return EchoRemotePlaybackQueue(
        currentTrackId = optText("currentTrackId") ?: optText("currentId"),
        items = items,
        totalCount = optInt("totalCount", optInt("total", items.size)).coerceAtLeast(items.size),
        revision = optLong("revision", -1).takeIf { it >= 0 },
        currentQueueId = optText("currentQueueId"),
    )
}

internal fun EchoRemoteEndpoint.resolveEventsUrl(raw: String?): HttpUrl? {
    val value = raw?.trim()?.takeIf { it.isNotBlank() } ?: return null
    val base = HttpUrl.Builder().scheme(scheme).host(host).port(port).build()
    return base.resolve(value)?.takeIf {
        it.scheme == base.scheme && it.host == base.host && it.port == base.port &&
            it.username.isEmpty() && it.password.isEmpty()
    }
}
