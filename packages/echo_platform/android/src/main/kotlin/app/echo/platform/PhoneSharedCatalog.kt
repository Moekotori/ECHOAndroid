package app.echo.platform

import android.content.Context
import app.echo.android.connect.EchoLinkCastFormat
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.connect.EchoLinkCastPublication
import app.echo.android.connect.EchoPhoneLibraryPage
import app.echo.android.connect.EchoPhoneLibraryRoutes
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.model.connect.EchoRemoteSourceRange
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.library.LibraryPlaybackSupport
import kotlinx.coroutines.runBlocking

internal class PhoneSharedCatalog(context: Context, local: LocalLibrary) {
    val media = PhoneSharedMedia(context.contentResolver, context)
    private val tracks = local.sharedTracks()
    private val catalog = local.sharedCatalog()
    private val lyrics = PhoneSharedLyrics(local.trackLyrics)

    fun routes(token: String, origin: String) = EchoPhoneLibraryRoutes(
        token = token,
        baseUrl = origin,
        page = { query, offset, limit -> runBlocking {
            val (rows, total) = tracks.page(query, offset, limit)
            EchoPhoneLibraryPage(rows.map(::sharedPublication), total)
        } },
        track = { id -> runBlocking { tracks.publishedTrack(id)?.let(::sharedPublication) } },
        catalog = { query -> runBlocking { catalog.page(query) } },
        lyrics = { id -> runBlocking { tracks.publishedTrack(id)?.let { lyrics.read(it) } } },
        canRead = { item -> media.open(item.uri, 0)?.use { true } == true },
    )

    suspend fun describe(ids: List<String>): List<Map<String, Any?>> {
        val byId = ids.distinct().associateWith { id ->
            val row = tracks.publishedTrack(id) ?: throw LibraryFailure("trackMissing", "Shared song was not found")
            val item = sharedPublication(row)
            media.open(item.uri, 0)?.close() ?: throw LibraryFailure("trackUnreadable", "Shared song cannot be opened")
            mapOf(
                "id" to item.trackId,
                "title" to item.title,
                "artist" to item.artist,
                "album" to item.album,
                "durationMs" to item.durationMs,
                "hasArtwork" to (item.artworkUrl != null),
                "audio" to item.format?.let {
                    mapOf("mimeType" to it.mimeType, "codec" to it.codec, "sampleRateHz" to it.sampleRateHz,
                        "bitDepth" to it.bitDepth, "channelCount" to it.channelCount)
                },
                "sourceRange" to item.sourceRange?.let {
                    mapOf("startSeconds" to it.startSeconds, "endSeconds" to it.endSeconds)
                },
            )
        }
        return ids.map { checkNotNull(byId[it]) }
    }
}

/** 曲库共享和 DLNA / Chromecast 投放共用的发布信息：原文件、标签与 CUE 区间。 */
internal fun sharedPublication(row: LibraryTrackEntity): EchoLinkCastPublication {
    if (app.echo.android.model.library.CueProgram.from(row.contentUri).needsAudio) {
        return EchoLinkCastPublication(
            token = "local-library", trackId = row.id, uri = row.contentUri, title = row.title.take(512),
            artist = row.artist.take(512), album = row.album?.take(512), durationMs = row.durationMs,
            mimeType = "audio/wav", artworkUrl = row.artworkUri?.takeIf(EchoLinkCastPolicy::isLocalFileUri),
            format = EchoLinkCastFormat.fromTrack("cue.wav", "audio/wav", row.sampleRateHz, null, null, "pcm"),
        )
    }
    val isDsd = row.dsdChannelCount != null || row.mimeType == "audio/x-wavpack-dsd" ||
        LibraryPlaybackSupport.isDsd(row.mimeType, row.fileName)
    val exact = CueSheetPolicy.clipRangeUs(row.contentUri)
    val cdPcm = CueSheetPolicy.cdImagePcm(row.contentUri)
    return EchoLinkCastPublication(
        token = "local-library",
        trackId = row.id,
        uri = CueSheetPolicy.playbackUri(row.contentUri),
        title = row.title.take(512),
        artist = row.artist.take(512),
        album = row.album?.take(512),
        durationMs = row.durationMs,
        mimeType = row.mimeType,
        artworkUrl = row.artworkUri?.takeIf(EchoLinkCastPolicy::isLocalFileUri),
        format = EchoLinkCastFormat.fromTrack(
            row.fileName ?: row.contentUri, row.mimeType,
            if (cdPcm != null) CueSheetPolicy.CdSampleRate else row.sampleRateHz,
            if (cdPcm != null) 16 else 1.takeIf { isDsd },
            if (cdPcm != null) 2 else row.dsdChannelCount,
            if (cdPcm != null) "pcm" else "dsd".takeIf { isDsd },
        ),
        sourceRange = if (exact != null) {
            EchoRemoteSourceRange(exact.startUs / 1_000_000.0, exact.endUs?.div(1_000_000.0))
        } else if (row.clipStartMs > 0 || row.clipEndMs > 0 || CueSheetPolicy.isCueTrackId(row.id)) {
            EchoRemoteSourceRange(row.clipStartMs.coerceAtLeast(0) / 1000.0,
                row.clipEndMs.takeIf { it > row.clipStartMs }?.div(1000.0))
        } else null,
        mqa = row.mqa,
        cdImagePcm = cdPcm,
    )
}
