package app.echo.platform

import app.echo.android.data.WatchedLibraryTree
import app.echo.android.model.library.LibraryScanPhase
import app.echo.android.model.library.LibraryScanProgress

/** Revalidate a coalesced request after playback, tag edits, manual scans or a retry delay. */
internal fun WatchedLibraryTree.stillDue(scheduled: WatchedLibraryTree, granted: Set<String>, readable: Boolean): Boolean =
    readable && uri in granted && rules.watch && uri == scheduled.uri && documentId == scheduled.documentId &&
        lastScanEpochMs == scheduled.lastScanEpochMs && lastScanAttemptEpochMs == scheduled.lastScanAttemptEpochMs

internal fun LibraryScanProgress.addFolderProgress(next: LibraryScanProgress): LibraryScanProgress = next.copy(
    scannedCount = scannedCount + next.scannedCount,
    scannedFiles = (scannedFiles ?: 0) + (next.scannedFiles ?: 0),
    insertedCount = insertedCount + next.insertedCount,
    updatedCount = updatedCount + next.updatedCount,
    deletedCount = deletedCount + next.deletedCount,
    skippedCount = skippedCount + next.skippedCount,
    unmatchedCueCount = unmatchedCueCount + next.unmatchedCueCount,
    skipReasons = (skipReasons.keys + next.skipReasons.keys).associateWith {
        (skipReasons[it] ?: 0) + (next.skipReasons[it] ?: 0)
    },
    skippedSamples = (skippedSamples + next.skippedSamples).take(40),
    importedPlaylistCount = importedPlaylistCount + next.importedPlaylistCount,
    playlistImportPartial = playlistImportPartial || next.playlistImportPartial,
)

/** A retry of one folder cannot clear pending actions for the other failed folders. */
internal fun ScanSnapshot.withPendingFolderRetries(previous: ScanSnapshot?): ScanSnapshot {
    if (automatic || folderCount != 1 || folderId == null || previous == null ||
        folderId !in previous.folderErrors) return this
    val remaining = previous.folderErrors.toMutableMap()
    when {
        progress.phase == LibraryScanPhase.Cancelled -> Unit
        error != null -> remaining[folderId] = error
        progress.playlistImportPartial -> remaining[folderId] = "partialPlaylists"
        else -> remaining.remove(folderId)
    }
    return copy(folderErrors = remaining)
}

internal data class ScanSnapshot(
    val id: String?,
    val folderId: String?,
    val progress: LibraryScanProgress,
    val error: String? = null,
    val automatic: Boolean = false,
    val folderCount: Int = 0,
    val folderIndex: Int? = null,
    val folderErrors: Map<String, String> = emptyMap(),
) {
    fun toChannel(): Map<String, Any?> = mapOf(
        "id" to id, "folderId" to folderId, "phase" to progress.phase.name.replaceFirstChar(Char::lowercaseChar),
        "scannedCount" to progress.scannedCount, "totalCount" to progress.totalCount,
        "scannedFiles" to progress.scannedFiles,
        "folderCount" to folderCount, "folderIndex" to folderIndex, "folderErrors" to folderErrors,
        "stage" to when {
            !progress.isScanning -> null
            progress.importingPlaylists -> "playlists"
            progress.discoveringFiles || progress.phase == LibraryScanPhase.Preparing -> "discovery"
            progress.phase == LibraryScanPhase.CleaningRemoved -> "finishing"
            else -> "tracks"
        },
        "insertedCount" to progress.insertedCount, "updatedCount" to progress.updatedCount,
        "deletedCount" to progress.deletedCount, "skippedCount" to progress.skippedCount,
        "unmatchedCueCount" to progress.unmatchedCueCount, "currentTitle" to progress.currentTitle,
        "error" to error, "automatic" to automatic,
        "importedPlaylists" to progress.importedPlaylistCount, "partialPlaylists" to progress.playlistImportPartial,
        "skipReasons" to progress.skipReasons.mapKeys { it.key.name },
        "skippedSamples" to progress.skippedSamples.map { mapOf("reason" to it.reason.name, "name" to it.name, "path" to it.path) },
    )
}
