package app.echo.android.ui.library

import androidx.compose.runtime.*
import app.echo.android.EchoAndroidViewModel
import app.echo.android.feature.library.LibraryMediaTools
import app.echo.android.feature.library.TrackInfoAudioFormat
import app.echo.android.feature.library.TrackInfoFileTags
import app.echo.android.data.inspectLocalAudioTags
import app.echo.android.model.library.CueSheetPolicy
import android.net.Uri
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.ui.platform.LocalContext

@Composable
internal fun rememberLibraryMediaTools(viewModel: EchoAndroidViewModel): LibraryMediaTools {
    val resolver = LocalContext.current.applicationContext.contentResolver
    return remember(viewModel, resolver) {
        val tools = viewModel.mediaInspection
        LibraryMediaTools(
            previewEncoding = { track, charset -> tools.encoding.preview(track.id, charset) },
            applyEncoding = { track, value -> tools.encoding.apply(track.id, value) },
            restoreEncoding = { track -> tools.encoding.restore(track.id) },
            images = tools.images::load,
            previewFolder = { track, charset -> tools.encoding.previewFolder(track.id, charset) },
            applyFolder = tools.encoding::applyFolder,
            containingPlaylists = { track -> viewModel.playlistTools.containingPlaylists(track.id) },
            setRating = { track, rating -> viewModel.setTrackRating(track.id, rating) },
            inspectFileTags = { track ->
                val uri = Uri.parse(CueSheetPolicy.playbackUri(track.uri))
                if (uri.scheme !in listOf("file", "content") || CueSheetPolicy.isCueTrackId(track.id)) null
                else withContext(Dispatchers.IO) {
                    val inspection = try {
                        resolver.inspectLocalAudioTags(uri)
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (_: Exception) {
                        null
                    }
                    inspection?.let { result ->
                        val tags = result.tags
                        val format = result.ape?.let { ape ->
                            val bitrate = track.sizeBytes.takeIf { it > 0 && it <= Long.MAX_VALUE / 8000 }
                                ?.let { it * 8000 / ape.durationMs.coerceAtLeast(1) }
                                ?.takeIf { it in 1..Int.MAX_VALUE.toLong() }?.toInt()
                            TrackInfoAudioFormat("APE", ape.sampleRateHz, ape.bitDepth, ape.channels, bitrate)
                        }
                        TrackInfoFileTags(
                            audioFormat = format,
                            trackTotal = tags?.trackTotal,
                            discTotal = tags?.discTotal,
                            albumGainDb = tags?.replayGainAlbumGainDb,
                            tailReadFailed = result.tailReadFailed,
                            embeddedRating = tags?.rating,
                            verifiedMimeType = result.verifiedMimeType,
                            durationMs = result.ape?.durationMs,
                            composer = tags?.composer,
                            genre = tags?.genre,
                            year = tags?.year,
                        )
                    }
                }
            },
        )
    }
}
