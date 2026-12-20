package app.echo.platform

import app.echo.android.data.WatchedLibraryTree
import app.echo.android.model.library.LibraryScanPhase
import app.echo.android.model.library.LibraryScanProgress
import app.echo.android.model.library.LibraryScanSkipReason
import app.echo.android.model.library.LibraryScanSkippedItem
import org.junit.Assert.*
import org.junit.Test

class LocalScanStatusTest {
    @Test fun pendingChangesAreRevalidatedWhenStorageBecomesIdle() {
        val scheduled = WatchedLibraryTree("content://example/tree", "primary:Music", lastScanEpochMs = 123)
        val grants = setOf(scheduled.uri)
        assertTrue(scheduled.stillDue(scheduled, grants, true))
        assertFalse(scheduled.stillDue(scheduled, emptySet(), true))
        assertFalse(scheduled.stillDue(scheduled, grants, false))
        assertFalse(scheduled.copy(rules = scheduled.rules.copy(watch = false)).stillDue(scheduled, grants, true))
        assertFalse(scheduled.copy(lastScanAttemptEpochMs = 456).stillDue(scheduled, grants, true))
        assertFalse(scheduled.copy(lastScanEpochMs = 456).stillDue(scheduled, grants, true))
    }

    @Test fun folderProgressKeepsCountsFailuresAndBoundedSamples() {
        val reason = LibraryScanSkipReason.Size
        val first = LibraryScanProgress(
            phase = LibraryScanPhase.Completed, scannedFiles = 2, scannedCount = 4,
            insertedCount = 3, skippedCount = 1, importedPlaylistCount = 1,
            skipReasons = mapOf(reason to 1), skippedSamples = List(39) { LibraryScanSkippedItem(reason, "song") },
        )
        val current = LibraryScanProgress(
            phase = LibraryScanPhase.QueryingMediaStore, scannedFiles = 4, scannedCount = 5,
            updatedCount = 2, skippedCount = 2, skipReasons = mapOf(reason to 2),
            skippedSamples = List(3) { LibraryScanSkippedItem(reason, "next") },
        )
        val combined = first.addFolderProgress(current)
        val failures = mapOf("primary:Music" to "folderPermission")
        val scan = ScanSnapshot("request", "card:Live", combined, folderCount = 2, folderIndex = 2, folderErrors = failures)
        val wire = scan.toChannel()
        assertEquals(6, wire["scannedFiles"])
        assertEquals(9, wire["scannedCount"])
        assertEquals(3, wire["insertedCount"])
        assertEquals(2, wire["updatedCount"])
        assertEquals(1, wire["importedPlaylists"])
        assertEquals(3, wire["skippedCount"])
        assertEquals(mapOf("Size" to 3), wire["skipReasons"])
        assertEquals(40, (wire["skippedSamples"] as List<*>).size)
        assertEquals(failures, wire["folderErrors"])
        assertEquals("card:Live", wire["folderId"])
        assertEquals(2, wire["folderIndex"])
        assertEquals(2, wire["folderCount"])
        assertEquals("tracks", wire["stage"])
    }

    @Test fun retryConsumesOnlyTheSelectedFailureAndCancellationKeepsIt() {
        val failures = mapOf("first" to "folderPermission", "second" to "storageOffline")
        val complete = LibraryScanProgress(phase = LibraryScanPhase.Completed, isCompleted = true)
        val previous = ScanSnapshot("all", null, complete, folderCount = 3, folderErrors = failures)
        val retry = ScanSnapshot("retry", "first", complete, folderCount = 1)
        val cancelled = retry.copy(progress = complete.copy(phase = LibraryScanPhase.Cancelled))
        assertEquals(failures, cancelled.withPendingFolderRetries(previous).folderErrors)
        val remaining = retry.withPendingFolderRetries(previous)
        assertEquals(mapOf("second" to "storageOffline"), remaining.folderErrors)
        assertTrue(retry.copy(folderId = "second").withPendingFolderRetries(remaining).folderErrors.isEmpty())
        assertTrue(retry.copy(automatic = true).withPendingFolderRetries(previous).folderErrors.isEmpty())
    }

    @Test fun stagesReflectTheWorkStillRunningAndEndOnCancellation() {
        fun stage(phase: LibraryScanPhase, discovery: Boolean = false, playlists: Boolean = false) =
            ScanSnapshot("run", null, LibraryScanProgress(
                phase = phase, discoveringFiles = discovery, importingPlaylists = playlists,
            )).toChannel()["stage"]
        assertEquals("discovery", stage(LibraryScanPhase.Preparing))
        assertEquals("discovery", stage(LibraryScanPhase.QueryingMediaStore, discovery = true))
        assertEquals("finishing", stage(LibraryScanPhase.CleaningRemoved))
        assertEquals("playlists", stage(LibraryScanPhase.WritingDatabase, playlists = true))
        assertNull(stage(LibraryScanPhase.Cancelled, playlists = true))
        assertNull(stage(LibraryScanPhase.Error))
    }
}
