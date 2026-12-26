package app.echo.platform

import android.net.Uri
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.data.*
import app.echo.android.model.connect.*
import app.echo.android.model.library.EchoSmartPlaylistRule
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

/** Runs in the library test APK, with two independent catalogs and a private archive. */
class LibraryRecoveryTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun song(id: String, name: String = id, duration: Long = 60000) = LibraryTrackEntity(
        id = id, contentUri = "content://fixture/$id", title = name, artist = "Band", albumArtist = "Band",
        album = "Record", artworkUri = null, durationMs = duration, trackNumber = 1, discNumber = 1,
        year = 2020, mimeType = "audio/flac", sizeBytes = 90000, dateModifiedSeconds = 12000,
        source = "saf", normalizedTitle = name.lowercase(), normalizedArtist = "band", normalizedAlbum = "record",
    )

    private inner class Library {
        val db = Room.inMemoryDatabaseBuilder(context, EchoLibraryDatabase::class.java).build()
        val repo = EchoLibraryRepository(db, MediaStoreTrackScanner(context),
            DocumentTreeTrackScanner(context.contentResolver), appContext = context)
        val tools = LocalLibraryTools(context, db, repo)
        val backup = LocalBackup(context, db, repo, tools, LocalLibraryFiles(context.contentResolver, db, repo),
            LocalTrackLyrics(context) { null }, LocalLyricsFont(context, EchoSettingsStore(context)))

        suspend fun add(vararg tracks: LibraryTrackEntity) = db.trackDao().upsertScanBatch(tracks.toList())
    }

    private fun checkLibraries(block: suspend (Library, Library, Uri) -> Unit) = runBlocking {
        val a = Library()
        val b = Library()
        val file = File.createTempFile("library", ".zip", context.cacheDir)
        try {
            block(a, b, Uri.fromFile(file))
        } finally {
            a.db.close()
            b.db.close()
            file.delete()
        }
    }

    @Test fun locateAfterReversingModifiedTimeUsesTheSameOrderAsTheList() = checkLibraries { a, _, _ ->
        val rows = (0..110).map { song("s$it").copy(dateModifiedSeconds = 12000L + it) }
        a.add(*rows.toTypedArray())
        val oldest = app.echo.android.model.library.LibraryTrackSortMode.ModifiedOldest
        val newest = app.echo.android.model.library.LibraryTrackSortMode.RecentlyUpdated
        val id = a.db.localBrowsePage("", 0, 10, oldest, app.echo.android.model.library.LibraryTrackFilter())
            .first.first().id
        assertEquals("s0", id)
        assertEquals(0, a.repo.localTrackIndex(id, "", oldest))
        assertEquals(110, a.repo.localTrackIndex(id, "", newest))
        assertEquals(id, a.db.localBrowsePage("", 110, 10, newest, app.echo.android.model.library.LibraryTrackFilter())
            .first.single().id)
    }

    @Test fun freshlyExportedBackupRestoresInPlaceAndOnAnEmptyCatalogWithHistory() = checkLibraries { a, b, file ->
        a.add(song("A"))
        b.add(song("A"))
        repeat(28) { i ->
            a.db.playEventDao().insert(LibraryPlayEventEntity(trackId = "A", title = "A", artist = "Band",
                album = null, artworkUri = null, source = "saf", durationMs = 60000, listenedMs = 18000,
                playedAtEpochMs = 1700000000000L + i, localEpochDay = 20000, localHour = 18))
        }
        a.backup.export(file, mapOf("trackFadeSeconds" to 1.5, "keepOutro" to true))
        for (target in listOf(a, b)) {
            val plan = target.backup.prepare(file)
            val restored = target.backup.restore(plan["session"] as String)
            assertEquals(true, (restored["settings"] as Map<*, *>)["keepOutro"])
            assertEquals(28, target.db.playEventDao().backupEvents().size)
        }
    }

    @Test fun unmatchedAndStaleEditionsNeverWriteToTheWrongTrack() = checkLibraries { a, b, file ->
        a.add(song("source", "Song", 120000))
        a.repo.toggleFavorite("source")
        a.repo.createOrderedLocalPlaylist("Road", listOf("source"))
        b.add(song("short", "Song"), song("long", "Song", 180000))
        a.backup.export(file, emptyMap())
        val plan = b.backup.prepare(file)
        assertEquals(1, plan["missing"])
        val result = b.backup.restore(plan["session"] as String)
        assertEquals(plan["missing"], result["missing"])
        assertTrue(b.db.playlistDao().getFavoriteTrackIds().isEmpty())
        assertTrue(b.db.playlistDao().getPlaylistsBySource("mediastore").isEmpty())
        b.add(song("exact", "Song", 120000))
        val matched = b.backup.prepare(file)
        assertEquals(0, matched["missing"])
        b.add(song("second", "Song", 120000))
        try {
            b.backup.restore(matched["session"] as String)
            fail("The unique match changed")
        } catch (e: LibraryFailure) {
            assertEquals("backupChanged", e.code)
        }
        assertTrue(b.db.playlistDao().getFavoriteTrackIds().isEmpty())
    }

    @Test fun hiddenMembershipAndRatingSurviveRestoreAndSync() = checkLibraries { a, b, file ->
        for (library in listOf(a, b)) library.add(song("A"), song("B"), song("C"))
        val order = listOf("A", "B", "A")
        a.repo.createOrderedLocalPlaylist("Trip", order, preserveOccurrences = true)
        a.repo.setLocalTrackRating("A", 5)
        a.tools.hide("B")
        a.backup.export(file, emptyMap())
        val plan = b.backup.prepare(file)
        assertEquals(1, plan["ratings"])
        assertEquals(1, plan["hidden"])
        b.backup.restore(plan["session"] as String)
        assertEquals(5, b.db.trackDao().getTrackById("A")?.localRating)
        assertEquals(setOf("B"), b.repo.hiddenTrackIds(listOf("B")))
        val id = b.db.playlistDao().getPlaylistsBySource("mediastore").single().id
        assertEquals(order, b.db.playlistDao().getPlaylistTrackIds(id))
        val current = b.repo.syncSnapshot("android:$id")
        assertEquals(listOf("A", "A"), current.tracks.map { it.title })
        val addition = EchoSyncTrackRef("C", "Band", "Record", 60000)
        b.repo.replaceSyncState(current.revision, current.copy(tracks = current.tracks + addition))
        b.repo.restoreHiddenTracks(listOf("B"))
        assertEquals(order + "C", b.db.playlistDao().getPlaylistTrackIds(id))
    }

    @Test fun conflictsRequireAnExplicitChoice() = checkLibraries { a, b, file ->
        for (library in listOf(a, b)) library.add(song("same"))
        a.repo.saveBookmark("same", 22000, "Backup")
        b.repo.saveBookmark("same", 22000, "Current")
        a.repo.saveSmartPlaylist(null, "Focus", EchoSmartPlaylistRule(artist = "Backup"))
        val local = b.repo.saveSmartPlaylist(null, "Focus", EchoSmartPlaylistRule(artist = "Current"))
        a.backup.export(file, emptyMap())
        val plan = b.backup.prepare(file)
        assertEquals(2, plan["skipped"])
        b.backup.restore(plan["session"] as String)
        assertEquals("Current", b.repo.exportBackupBookmarks().single().label)
        assertEquals("Current", b.repo.smartPlaylistRule(local.id)?.artist)
        val copy = b.backup.prepare(file)
        b.backup.restore(copy["session"] as String, "copy", true)
        assertEquals("Backup", b.repo.exportBackupBookmarks().single().label)
        assertEquals("Current", b.repo.smartPlaylistRule(local.id)?.artist)
        assertEquals("Backup", b.repo.exportBackupPlaylists().single { it.name == "Focus (2)" }.smartRule?.artist)
    }

    @Test fun pointsAndRangesRemainDistinctAndPagePastThirty() = checkLibraries { a, b, file ->
        for (library in listOf(a, b)) library.add(song("test"))
        for (i in 1..35) a.repo.saveBookmark("test", i * 1000L, "Shared $i")
        val ref = EchoSyncTrackRef("test", "Band", "Record", 60000)
        val range = EchoPersonalBookmark(ref, 1000, "Shared range", 4000)
        val state = EchoPersonalState(bookmarks = listOf(range))
        try {
            a.repo.applyPersonalStateRecords(state)
            assertTrue(range in a.repo.personalStateRecords().bookmarks)
            val rows = (0..35 step 5).flatMap { a.tools.moments.search("Shared", it, 5) }
            assertEquals(36, rows.map { it["id"] }.distinct().size)
            assertEquals(4000L, rows.first()["endMs"])
            assertNull(rows[1]["endMs"])
            assertEquals(35000L, a.tools.moments.resolve("Shared", rows.last()["id"] as String).startMs)
            a.backup.export(file, emptyMap())
            a.tools.clips.observe("test").first().forEach { a.tools.clips.delete(it.id) }
            b.backup.restore(b.backup.prepare(file)["session"] as String)
            assertTrue(range in b.repo.personalStateRecords().bookmarks)
            assertEquals(35, b.repo.exportBackupBookmarks().size)
        } finally {
            a.tools.clips.observe("test").first().forEach { a.tools.clips.delete(it.id) }
        }
    }

    @Test fun queueSavesAreAtomicAndRespectOccurrences() = checkLibraries { a, _, _ ->
        a.add(song("A"), song("B"))
        val members = LocalPlaylistMembers(a.db, a.repo)
        assertEquals(0, members.saveQueue(null, "Empty", listOf("cloud:outside"))["added"])
        assertTrue(a.db.playlistDao().getPlaylistsBySource("mediastore").isEmpty())
        val mixed = listOf("A", "cloud:outside", "B", "A")
        assertEquals(listOf("A", "B", "A"), members.eligible(mixed))
        assertEquals(mapOf("added" to 3, "skipped" to 1), members.saveQueue(null, "Queue", mixed))
        val id = a.db.playlistDao().getPlaylistsBySource("mediastore").single().id
        members.saveQueue(id, null, listOf("B", "B"))
        assertEquals(listOf("A", "B", "A", "B", "B"), a.db.playlistDao().getPlaylistTrackIds(id))
    }
}
