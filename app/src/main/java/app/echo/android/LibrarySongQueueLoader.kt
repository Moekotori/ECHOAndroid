package app.echo.android

import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.EchoSettingsStore
import app.echo.android.data.LibrarySongQueuePage
import app.echo.android.data.resolvePreferredTrackVersions
import app.echo.android.model.connect.EchoRemoteConnectionState
import app.echo.android.model.error.EchoErrorLog
import app.echo.android.model.error.EchoErrorSource
import app.echo.android.playback.EchoLibraryQueuePage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.first

/** Holds the original sort and filters without retaining the library screen or ViewModel. */
internal class LibrarySongQueueLoader(
    private val application: EchoApplication,
    private val settingsStore: EchoSettingsStore,
    private val repository: EchoLibraryRepository,
    private val source: String,
    private val query: LibrarySongQuery,
) {
    fun nextPage(cursor: LibrarySongQueuePage.Cursor): suspend () -> EchoLibraryQueuePage = {
        val page = repository.queueAroundTrack(
            query = query.text,
            anchorTrackId = cursor.lastTrackId,
            selectedLibrarySource = source,
            limit = PageSize,
            sort = query.sort,
            filter = query.filter,
            after = cursor,
        )
        val tracks = try {
            val linked = application.echoLinkSession.client.status.value.connectionState == EchoRemoteConnectionState.Connected
            val readiness = trackVersionSourceReadiness(settingsStore.appSettings.first(), linked, application.oneDriveLibrary.connectedSourceId)
            repository.resolvePreferredTrackVersions(page.tracks, readiness)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            EchoErrorLog.record(EchoErrorSource.Library, "Song version selection failed", throwable = error)
            page.tracks
        }
        EchoLibraryQueuePage(tracks, page.next?.let(::nextPage))
    }

    private companion object {
        const val PageSize = 200
    }
}
