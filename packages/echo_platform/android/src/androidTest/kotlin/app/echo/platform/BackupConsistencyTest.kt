package app.echo.platform

import android.net.Uri
import androidx.room.Room
import androidx.room.withTransaction
import org.json.JSONArray
import org.json.JSONObject
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.data.*
import app.echo.android.model.connect.*
import app.echo.android.model.library.*
import io.flutter.plugin.common.MethodCall
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class BackupConsistencyTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun song(key: String, title: String = key, duration: Long = 60000) = LibraryTrackEntity(
        id = key, contentUri = "content://example/$key", title = title, artist = "Band", album = "Album", albumArtist = "Band",
        artworkUri = null, durationMs = duration, trackNumber = 1, discNumber = 1, year = 2020, mimeType = "audio/flac",
        sizeBytes = 90000, dateModifiedSeconds = 12000, source = "saf",
    ).withFixtureKeys()
    // The data module's scan mapper is internal. Populate the search keys
    // used for backup matching on these ASCII-only fixtures.
    private fun LibraryTrackEntity.withFixtureKeys() = copy(
        normalizedTitle = title.lowercase(),
        normalizedArtist = artist.lowercase(),
        normalizedAlbum = album?.lowercase(),
        normalizedAlbumArtist = albumArtist?.lowercase(),
    )

    private inner class Fixture {
        val db = Room.inMemoryDatabaseBuilder(context, EchoLibraryDatabase::class.java).build()
        val repo = EchoLibraryRepository(
            db, MediaStoreTrackScanner(context), DocumentTreeTrackScanner(context.contentResolver),
            appContext = context,
        )
        val tools = LocalLibraryTools(context, db, repo)
        val backups = LocalBackup(context, db, repo, tools, LocalLibraryFiles(context.contentResolver, db, repo),
            LocalTrackLyrics(context) { null }, LocalLyricsFont(context, EchoSettingsStore(context)))
        suspend fun add(vararg songs: LibraryTrackEntity) = db.trackDao().upsertScanBatch(songs.toList())
    }

    private fun checkZip(probe: suspend (Fixture, Fixture, Uri) -> Unit) = runBlocking {
        val a = Fixture()
        val b = Fixture()
        val file = File.createTempFile("mobile-recovery-", ".zip", context.cacheDir)
        try {
            probe(a, b, Uri.fromFile(file))
        } finally {
            removeClips(a)
            a.db.close()
            b.db.close()
            file.delete()
        }
    }

    private suspend fun removeClips(f: Fixture) {
        val fixtureIds = setOf("old", "src", "keepid", "one", "two")
        f.tools.clips.observe("").first().filter { it.trackId in fixtureIds }.forEach { f.tools.clips.delete(it.id) }
    }

    @Test
    fun playlistBrowserReadsExistingPlaylistAndItsLayout() = checkZip { a, _, _ ->
        a.add(song("one"))
        val id = a.repo.createOrderedLocalPlaylist("Existing", listOf("one"))!!.id
        val library = LocalCollections(context, a.db, a.repo, FilePlaylistStore(context, a.db))
        suspend fun page(sort: String, scope: String? = null) = library.call(MethodCall("collection", mapOf(
            "kind" to "playlists", "page" to 1, "query" to "", "groupSort" to sort, "playlistScope" to scope,
        ))) as Map<*, *>
        val first = page("name")
        assertEquals(1, first["total"])
        val row = (first["entries"] as List<*>).single() as Map<*, *>
        assertEquals(id, row["id"])
        assertEquals(1, row["count"])
        assertEquals("", row["folder"])
        assertEquals(false, row["pinned"])
        assertEquals(1, page("count", "regular")["total"])
        assertEquals(0, page("modified", "pinned")["total"])
    }

    @Test
    fun smartPlaylistUsesFilteredOrderForPlaybackAndStaticCopies() = checkZip { a, _, _ ->
        a.add(song("b", "Beta"), song("a", "Alpha"), song("c", "Other").copy(artist = "Guest", normalizedArtist = "guest"))
        val smart = a.repo.saveSmartPlaylist(null, "Band only", EchoSmartPlaylistRule(artist = "Band"))
        val library = LocalCollections(context, a.db, a.repo, FilePlaylistStore(context, a.db))
        val sorted = mapOf("sort" to "Title")
        assertEquals(listOf("a", "b"), library.playlistSongs(smart.id, "", sorted).map { it.id })
        a.repo.toggleFavorite("b")
        val filtered = sorted + ("favorites" to true)
        val copy = library.call(MethodCall("collectionChange", mapOf(
            "action" to "copyView", "id" to smart.id, "name" to "Just favorites", "browse" to filtered,
        ))) as String
        assertEquals(listOf("b"), a.db.playlistDao().getPlaylistTrackIds(copy))
    }

    @Test
    fun sameSongDifferentFolders() = checkZip { a, b, file ->
        val t = song("src", "Symphony").copy(relativePath = "Music/One/")
        a.add(t)
        a.repo.saveBookmark("src", 1000L, "point")
        a.repo.toggleFavorite("src")
        a.tools.clips.save("src", "range", 1000, 3500, 60000, "Symphony")
        a.backups.export(file, emptyMap())
        removeClips(a)
        b.add(
            t.copy(id = "one", contentUri = "content://fixture/one"),
            t.copy(id = "two", contentUri = "content://fixture/two", relativePath = "Music/Two/"),
        )
        val p = b.backups.prepare(file)
        val result = b.backups.restore(p["session"] as String)
        val liked = b.db.playlistDao().getFavoriteTrackIds()
        val points = b.repo.exportBackupBookmarks().size
        val clips = b.tools.clips.observe("").first().size
        assertEquals(listOf("one"), liked)
        assertEquals(1, points)
        assertEquals(1, clips)
        assertEquals(0, result["skipped"])
        removeClips(b)
    }

    @Test
    fun previewDriftForRangeOnly() = checkZip { a, b, file ->
        val t = song("old", "Before")
        a.add(t)
        a.tools.clips.save("old", "range", 1100, 3600, 60000, "Before")
        a.backups.export(file, emptyMap())
        removeClips(a)
        b.add(t.copy(id = "keepid"))
        val p = b.backups.prepare(file)
        assertEquals(1, p["clips"])
        b.add(song("keepid", "After"))
        val result = b.backups.restore(p["session"] as String)
        val saved = b.tools.clips.observe("keepid").first()
        val after = b.db.trackDao().getTrackById("keepid")?.title
        assertEquals("After", after)
        assertEquals(0, saved.size)
        assertEquals(1, result["skipped"])
        removeClips(b)
    }

    @Test
    fun historyVsStats() = checkZip { a, b, file ->
        a.add(song("T"))
        b.add(song("T"))
        val now = System.currentTimeMillis()
        val history = ListeningHistoryRepository(a.db)
        repeat(3) { i ->
            history.recordListen(ListeningHistoryListen("T", "T", "Band", "Album", null, "saf", 60000, 45000, now-120000L * i))
            a.repo.recordPlayback("T")
        }
        val list = a.repo.saveSmartPlaylist(null, "Unplayed", EchoSmartPlaylistRule(notPlayedDays = 7))
        fun stats(f: Fixture) = f.db.openHelper.readableDatabase.query(
            "SELECT COALESCE(SUM(playCount), 0) FROM library_playback_stats WHERE trackId = 'T'"
        ).use { it.moveToFirst(); it.getInt(0) }
        val before = a.db.trackDao().queryTracks(smartPlaylistQuery(list.id, 10)).size
        a.backups.export(file, emptyMap())
        val p = b.backups.prepare(file)
        val result = b.backups.restore(p["session"] as String)
        val listId = b.db.playlistDao().getPlaylistsBySource("mediastore").single().id
        val after = b.db.trackDao().queryTracks(smartPlaylistQuery(listId, 10)).size
        assertEquals(3, b.repo.exportListeningHistory().size)
        assertEquals(before, after)
        assertEquals(0, after)
        assertEquals(3, stats(b))
        assertEquals(3, result["history"])
        b.backups.restore(b.backups.prepare(file)["session"] as String)
        assertEquals(3, stats(b))
    }

    @Test
    fun reimportAfterScanLinksHistoryOnceToTheCorrectFolder() = checkZip { a, b, file ->
        val track = song("before", "Song").copy(relativePath = "Music/Edition/")
        a.add(track)
        val history = ListeningHistoryRepository(a.db)
        history.recordListen(ListeningHistoryListen(
            track.id, track.title, "Band", "Album", null, "saf", 60000, 45000, System.currentTimeMillis(),
        ))
        a.backups.export(file, emptyMap())
        suspend fun load() = b.backups.restore(b.backups.prepare(file)["session"] as String)
        assertEquals(1, load()["history"])
        assertTrue(b.db.playEventDao().backupEvents().single().trackId.startsWith("history:"))
        b.add(
            song("correct", "Song").copy(relativePath = "Music/Edition/"),
            song("other", "Song").copy(relativePath = "Music/Other/"),
        )
        repeat(2) {
            assertEquals(0, load()["history"])
            assertEquals("correct", b.db.playEventDao().backupEvents().single().trackId)
            b.db.openHelper.readableDatabase.query("SELECT trackId, playCount FROM library_playback_stats").use {
                assertEquals(1, it.count)
                assertTrue(it.moveToFirst())
                assertEquals("correct", it.getString(0))
                assertEquals(1, it.getInt(1))
            }
        }
    }

    @Test
    fun hidingMembersDoesNotRemoveOrRevealThemOnTheComputer() = checkZip { a, _, _ ->
        a.add(song("Open"), song("Quiet"))
        a.repo.toggleFavorite("Quiet")
        val list = a.repo.createOrderedLocalPlaylist(
            "List", listOf("Quiet", "Open", "Quiet"), preserveOccurrences = true,
        )!!
        a.repo.saveBookmark("Quiet", 1500L, "Local")
        ListeningHistoryRepository(a.db).recordListen(ListeningHistoryListen(
            "Quiet", "Quiet", "Band", "Album", null, "saf", 60000, 45000, System.currentTimeMillis(),
        ))
        val baselines = listOf("favorites", "android:${list.id}").map { a.repo.syncSnapshot(it) }
        a.tools.hide("Quiet")
        val personal = a.repo.personalStateRecords()
        assertTrue(personal.bookmarks.none { it.track.title == "Quiet" })
        assertTrue(personal.history.none { it.track.title == "Quiet" })
        for (base in baselines) {
            val phone = a.repo.syncSnapshot(base.key)
            val draft = EchoSyncReconcile.draft(phone, base, EchoSyncBaseline(base, base))
            val proposed = EchoSyncReconcile.resolve(draft, null).second
            assertTrue(proposed.tracks.none { it.title == "Quiet" })
            assertEquals(base.tracks, a.repo.protectHiddenSyncMembers(base, proposed).tracks)
            val clean = base.copy(tracks = emptyList())
            assertEquals(proposed, a.repo.protectHiddenSyncMembers(clean, proposed))
            val result = a.repo.replaceSyncState(phone.revision, phone)
            assertTrue(result.keptExisting)
        }
        assertEquals(listOf("Quiet"), a.db.playlistDao().getFavoriteTrackIds())
        assertEquals(listOf("Quiet", "Open", "Quiet"), a.db.playlistDao().getPlaylistTrackIds(list.id))
    }

    @Test
    fun titleLimit() = checkZip { a, b, file ->
        val t = song("intro", "Intro").copy(relativePath = "Music/1/")
        a.add(t)
        a.repo.toggleFavorite("intro")
        a.backups.export(file, emptyMap())
        b.add(t.copy(id = "one"))
        b.add(*(2..100).map { song("other$it", "Intro").copy(artist = "Other $it", relativePath = "Music/$it/").withFixtureKeys() }.toTypedArray())
        val first = b.backups.prepare(file)
        b.add(song("other101", "Intro").copy(artist = "Other 101").withFixtureKeys())
        val p = b.backups.prepare(file)
        val result = b.backups.restore(p["session"] as String)
        assertEquals(1, first["matched"])
        assertEquals(1, p["matched"])
        assertEquals(1, result["favorites"])
        assertEquals("one", b.repo.matchPersonalStateTrack(EchoSyncTrackRef("Intro", "Band", "Album", 60000))?.id)
    }

    @Test
    fun sameNameReimport() = checkZip { a, b, file ->
        for (f in listOf(a, b)) f.add(song("X"), song("Y"))
        a.repo.createOrderedLocalPlaylist("Twin", listOf("X"))
        a.repo.createOrderedLocalPlaylist("Twin", listOf("Y"))
        a.backups.export(file, emptyMap())
        suspend fun names() = b.repo.exportBackupPlaylists().map { it.tracks.map { r -> r.title } }
        suspend fun load() = b.backups.restore(b.backups.prepare(file)["session"] as String)
        load()
        val first = names()
        val result = load()
        val second = names()
        assertEquals(2, first.size)
        assertEquals(0, result["skipped"])
        assertEquals(first.toSet(), second.toSet())
        assertEquals(2, second.size)
    }

    @Test
    fun mergeCeiling() = checkZip { a, b, file ->
        for (f in listOf(a, b)) f.add(song("X"), song("Y"))
        a.repo.createOrderedLocalPlaylist("Huge", List(10000) { "X" }, preserveOccurrences = true)
        val dest = b.repo.createOrderedLocalPlaylist("Huge", listOf("Y"))!!
        a.backups.export(file, emptyMap())
        val p = b.backups.prepare(file)
        b.backups.restore(p["session"] as String)
        val count = b.db.playlistDao().getPlaylistTrackIds(dest.id).size
        assertEquals(1, count)
        assertEquals(1, p["separatePlaylists"])
        repeat(2) {
            assertEquals(listOf(1, 10000), b.repo.exportBackupPlaylists().map { it.tracks.size }.sorted())
            b.backups.restore(b.backups.prepare(file)["session"] as String)
        }
        b.backups.export(file, emptyMap())
    }

    @Test
    fun previouslyOversizedListExportsOrderedPartsWithoutChangingOriginal() = checkZip { a, b, file ->
        for (fixture in listOf(a, b)) fixture.add(song("X"), song("Y"))
        val items = List(9999) { "X" }
        val id = a.repo.createOrderedLocalPlaylist("Old", items, preserveOccurrences = true)!!.id
        val dao = a.db.playlistDao()
        assertEquals(9999, a.repo.exportBackupPlaylists().single().tracks.size)
        val original = requireNotNull(dao.getPlaylist(id))
        val order = items + listOf("Y", "X")
        dao.replacePlaylist(original.copy(trackCount = order.size),
            order.mapIndexed { index, key -> LibraryPlaylistTrackEntity(id, key, index) })
        val parts = a.repo.exportBackupPlaylists()
        assertEquals(listOf(10000, 1), parts.map { it.tracks.size })
        assertEquals(order, parts.flatMap { list -> list.tracks.map { it.title } })
        assertEquals(parts, a.repo.exportBackupPlaylists())
        assertEquals(order, dao.getPlaylistTrackIds(id))
        a.backups.export(file, emptyMap())
        b.backups.restore(b.backups.prepare(file)["session"] as String)
        val recovered = b.repo.exportBackupPlaylists().sortedBy { it.name }
        assertEquals(order, recovered.flatMap { list -> list.tracks.map { it.title } })
    }

    @Test
    fun hiddenSync() = checkZip { a, _, _ ->
        a.add(song("Quiet"))
        a.repo.toggleFavorite("Quiet")
        val id = a.repo.createOrderedLocalPlaylist("List", listOf("Quiet"))!!.id
        a.tools.hide("Quiet")
        val fav = a.repo.syncSnapshot("favorites")
        val list = a.repo.syncSnapshot("android:$id")
        assertTrue(list.tracks.isEmpty())
        assertTrue(fav.tracks.isEmpty())
        assertEquals(listOf("Quiet"), a.db.playlistDao().getFavoriteTrackIds())
        assertEquals(listOf("Quiet"), a.db.playlistDao().getPlaylistTrackIds(id))
        assertNull(EchoSharedLocalLibrary(a.db).publishedTrack("Quiet"))
        assertEquals(0, EchoSharedLocalCatalog(a.db).page(EchoPhoneCatalogQuery("liked", 1, "", null, null)).total)
        assertEquals(0, LocalPlaylistMembers(a.db, a.repo).page(id, "", null, 1)!!.total)
    }

    @Test
    fun calibration() = checkZip { a, b, file ->
        val lyrics = LocalTrackLyrics(context) { null }
        a.add(song("old-song", "Lyric"))
        b.add(song("new-song", "Lyric"))
        lyrics.setTimingCalibration("old-song", mapOf("lyricStart" to 1000, "lyricEnd" to 45000, "audioStart" to 2000, "audioEnd" to 49000))
        try {
            a.backups.export(file, emptyMap())
            val p = b.backups.prepare(file)
            val result = b.backups.restore(p["session"] as String)
            assertEquals(1, p["lyrics"])
            assertEquals(0, result["skipped"])
            assertEquals(lyrics.timingCalibration("old-song"), lyrics.timingCalibration("new-song"))
        } finally {
            lyrics.setTimingCalibration("old-song", null)
            lyrics.setTimingCalibration("new-song", null)
        }
    }

    @Test
    fun pointEditsKeepLoopAndRejectStaleLabel() = checkZip { a, _, _ ->
        val id = "test-point"
        a.add(song(id))
        val moments = a.tools.moments
        a.tools.clips.save(id, "loop", 1000, 3500, 60000, id)
        try {
            moments.editPoint(id, 1000L, null, null, "point")
            val key = moments.points(id, 0).single()["id"] as String
            moments.editPoint(id, 1000L, key, "point", "renamed")
            val stale = runCatching { moments.editPoint(id, 1000L, key, "point", null) }
            assertEquals("bookmarkChanged", (stale.exceptionOrNull() as LibraryFailure).code)
            assertEquals("renamed", moments.points(id, 0).single()["label"])
            assertEquals(2, moments.search(id, 0, 40).size)
            moments.editPoint(id, 1000L, key, "renamed", null)
            assertTrue(moments.points(id, 0).isEmpty())
            assertEquals("loop", a.tools.clips.observe(id).first().single().label)
        } finally {
            a.tools.clips.observe(id).first().forEach { a.tools.clips.delete(it.id) }
        }
    }

    @Test
    fun recentShelfMatchesHistoryAcrossTiesHiddenRowsAndLongRepeats() = runBlocking {
        val a = Fixture()
        try {
            val library = LocalCollections(context, a.db, a.repo, FilePlaylistStore(context, a.db))
            val ids = (100..259).map { it.toString() }
            a.db.trackDao().upsertScanBatch(ids.map { song(it) })
            a.db.hiddenTrackDao().hide(listOf(LibraryHiddenTrackEntity("100", "", "", null, 1)))
            suspend fun event(id: String, time: Long) = a.db.playEventDao().insert(
                LibraryPlayEventEntity(trackId = id, title = id, artist = "Band", album = null,
                    artworkUri = null, source = "saf", durationMs = 60000, listenedMs = 35000,
                    playedAtEpochMs = time, localEpochDay = 20000, localHour = 18),
            )
            suspend fun recent(): List<String> {
                val feed = library.call(MethodCall("homeFeed", null)) as Map<*, *>
                return (feed["recent"] as List<*>).map { (it as Map<*, *>)["id"] as String }
            }
            a.db.withTransaction {
                ids.forEach { event(it, 1700000000000L) }
                event("missing", 1700000000001L)
            }
            assertEquals(ids.drop(1).take(10), recent())
            a.db.withTransaction {
                repeat(130) { event(ids.last(), 1700000010000L + it) }
            }
            assertEquals(listOf(ids.last()) + ids.drop(1).take(9), recent())
        } finally {
            a.db.close()
        }
    }

    @Test
    fun historyCursorTiesFiltersExportAndRemoval() = checkZip { a, _, file ->
        val now = System.currentTimeMillis()
        val history = ListeningHistoryRepository(a.db)
        val timeline = LocalHistoryEvents(a.db, history)
        a.add(song("T"), song("Quiet"))
        a.tools.hide("Quiet")
        suspend fun record(id: String, title: String, time: Long = now) =
            history.recordListen(ListeningHistoryListen(
                id, title, "Band", "Album", null, "saf", 60000, 45000, time,
            ))
        suspend fun page(vararg values: Pair<String, Any?>) =
            (timeline.call(MethodCall("listeningEvents", mapOf(*values))) as List<*>)
                .map { it as Map<*, *> }
        val first = record("T", "100%_[Song]")
        repeat(40) { record("T", "Song") }
        val rows = page()
        assertEquals(41, rows.size)
        val cursor = rows[39]
        val next = page("beforeId" to cursor["id"], "beforeTime" to cursor["playedAt"])
        assertEquals(first, next.single()["id"])
        assertEquals(first, page("query" to "%_").single()["id"])
        val export = MethodCall("exportListeningEvents", mapOf("title" to "List", "range" to "all"))
        assertEquals(41, timeline.export(context.contentResolver, file, export))
        val markdown = File(file.path!!).readText()
        assertTrue(markdown.contains("100%\\_\\[Song\\]"))
        assertEquals(41, markdown.lines().count { it.startsWith("- ") })
        timeline.call(MethodCall("deleteListeningEvent", mapOf("id" to first)))
        assertEquals(40, page().size)
        record("Quiet", "Hidden", now - 32L * 86400000L)
        record("Gone", "Removed")
        assertEquals(1, timeline.call(MethodCall("pruneListeningEvents", null)))
        assertEquals(40, page("range" to "month").size)
        assertEquals(41, page().size)
        assertEquals("Quiet", page("query" to "hidden").single()["trackId"])
        timeline.call(MethodCall("clearListeningEvents", null))
        assertTrue(page().isEmpty())
    }

    @Test
    fun legacySettings() = checkZip { _, b, file ->
        val version = app.echo.android.model.backup.EchoBackupDocument.CurrentVersion
        val legacy = org.json.JSONObject().put("version", version).put("settings", org.json.JSONObject().put("themeMode", "dark").put("appLanguage", "en"))
        val doc = EchoBackupCodec.decode(legacy.toString())
        File(file.path!!).writeText(EchoBackupCodec.encode(doc))
        val plan = b.backups.prepare(file)
        val result = b.backups.restore(plan["session"] as String)
        assertEquals("dark", doc.settings.themeMode)
        assertEquals(2, plan["settings"])
        assertEquals(mapOf("theme" to "深色", "language" to "en"), result["settings"])
    }

    private suspend fun Fixture.importZip(file: Uri, mode: String = "keep") =
        backups.restore(backups.prepare(file)["session"] as String, mode)

    private suspend fun Fixture.listen(track: LibraryTrackEntity, time: Long, heard: Long = 35000) {
        ListeningHistoryRepository(db).recordListen(ListeningHistoryListen(
            track.id, track.title, track.artist, track.album, null, "saf", track.durationMs, heard, time,
        ))
    }

    private fun edition(id: String, folder: String) = song(id, "Studio").copy(relativePath = "Music/$folder/")

    @Test
    fun partialScanMustNotAttachTheOtherEditionToTheOnlyMatch() = checkZip { a, b, file ->
        val second = edition("two", "B")
        a.add(edition("one", "A"), second)
        a.repo.createOrderedLocalPlaylist("Set", listOf("one", "two"))
        a.repo.toggleFavorite("two")
        a.repo.saveBookmark("two", 3000, "B")
        a.tools.clips.save("two", "B", 1000, 2500, 60000, "Studio")
        a.listen(second, System.currentTimeMillis())
        a.backups.export(file, emptyMap())
        removeClips(a)
        b.add(edition("first", "A"))
        val plan = b.backups.prepare(file)
        assertEquals(1, plan["matched"])
        assertEquals(1, plan["missing"])
        b.backups.restore(plan["session"] as String)
        val dao = b.db.playlistDao()
        val id = dao.getPlaylistsBySource("mediastore").single().id
        assertEquals(listOf("first"), dao.getPlaylistTrackIds(id))
        assertTrue(dao.getFavoriteTrackIds().isEmpty())
        assertTrue(b.repo.exportBackupBookmarks().isEmpty())
        assertTrue(b.tools.clips.observe("first").first().isEmpty())
        assertTrue(b.db.playEventDao().backupEvents().single().trackId.startsWith("history:"))
        b.add(edition("keepid", "B"))
        b.importZip(file)
        assertEquals(listOf("first", "keepid"), dao.getPlaylistTrackIds(id))
        assertEquals("keepid", dao.getFavoriteTrackIds().single())
        assertEquals("Music/B/", b.repo.exportBackupBookmarks().single().track.relativePath)
        assertEquals("keepid", b.db.playEventDao().backupEvents().single().trackId)
        assertEquals(1, b.tools.clips.observe("keepid").first().size)
    }

    @Test
    fun historyKeepsFolderAcrossIntermediateBackupBeforeScan() = checkZip { a, b, file ->
        val song = edition("src", "B")
        a.add(song)
        a.listen(song, System.currentTimeMillis())
        a.backups.export(file, emptyMap())
        b.importZip(file)
        assertEquals(song.relativePath, b.repo.exportListeningHistory().single().track.relativePath)
        b.backups.export(file, emptyMap())
        b.add(edition("one", "A"), edition("two", "B"))
        b.importZip(file)
        assertEquals("two", b.db.playEventDao().backupEvents().single().trackId)
    }

    @Test
    fun simultaneousEventsPreserveBothDurationsAndRemainIdempotent() = checkZip { a, b, file ->
        val time = System.currentTimeMillis()
        for (track in listOf(edition("one", "A"), edition("two", "B"))) {
            a.add(track)
            b.add(track)
            a.listen(track, time, if (track.id == "one") 33000 else 45000)
        }
        a.backups.export(file, emptyMap())
        assertEquals(2, b.importZip(file)["history"])
        assertEquals(0, b.importZip(file)["history"])
        val rows = b.db.playEventDao().backupEvents()
        assertEquals(2, rows.size)
        assertEquals(mapOf("one" to 33000L, "two" to 45000L), rows.associate { it.trackId to it.listenedMs })
    }

    @Test
    fun favoriteOrderAndIdenticallyNamedRulesSurviveRepeatedImport() = checkZip { a, b, file ->
        for ((i, id) in "MZANKFYGWD".map { it.toString() }.withIndex()) {
            a.add(song(id))
            b.add(song(id))
            a.db.playlistDao().upsertFavorite(LibraryFavoriteEntity(id, 1700000000000L + i))
        }
        for (days in listOf(7, 30)) a.repo.saveSmartPlaylist(null, "Mix", EchoSmartPlaylistRule(notPlayedDays = days))
        a.backups.export(file, emptyMap())
        b.importZip(file)
        assertEquals(0, b.backups.prepare(file)["ruleConflicts"])
        b.importZip(file, "copy")
        assertEquals(listOf(7, 30), b.repo.exportBackupPlaylists().mapNotNull { it.smartRule?.notPlayedDays }.sorted())
        assertEquals(a.repo.syncSnapshot("favorites").tracks, b.repo.syncSnapshot("favorites").tracks)
    }

    @Test
    fun fileListIdentityAndOverflowAreResolvedBeforeWriting() = checkZip { a, _, _ ->
        val store = FilePlaylistStore(context, a.db)
        val lists = BackupFileLists(context.contentResolver, a.db, store)
        repeat(2) { for (key in listOf("A", "B")) store.restore("Twin", listOf(song(key))) }
        val twins = a.db.playlistDao().getPlaylistsBySource(LibrarySource.FilePlaylist.id)
        assertEquals(listOf("A", "B"), twins.map { store.read(it.id).single().title }.sorted())
        val original = store.createFromTracks("Long", List(FilePlaylistStore.MaxEntries) { song("k$it") })
        val track = song("extra")
        val ref = FileRef(Uri.parse(track.contentUri), null, 0)
        suspend fun preview() = lists.plan(listOf(FileListBackup("Long", listOf(ref), original.id)),
            mapOf(ref to FileMatch(ref.original)))
        val plan = preview()
        assertEquals(1, plan.separate)
        assertNull(plan.destinations.single().target)
        store.restore("Long", listOf(track), planned = true)
        assertEquals(FilePlaylistStore.MaxEntries, store.read(original.id).size)
        assertNotNull(preview().destinations.single().target)
        assertEquals(0, preview().separate)
    }

    @Test
    fun archivePreservesOnlyKnownOccurrencesAndExportsPersonalSelections() = checkZip { a, b, file ->
        a.add(song("Gone"), song("Stay"))
        val list = a.repo.createOrderedLocalPlaylist("Set", listOf("Gone", "Stay", "Gone"), preserveOccurrences = true)!!
        val base = a.repo.syncSnapshot("android:" + list.id)
        val refs = JSONArray()
        for (pos in listOf(0, 2)) refs.put(JSONObject().put("id", list.id).put("position", pos))
        val json = JSONObject().put("uri", "content://example/Gone").put("title", "Gone").put("artist", "Band")
            .put("album", "Album").put("source", "saf").put("duration", 60000).put("size", 90000)
            .put("modified", 12000).put("favoriteAt", 500L).put("localRating", 4).put("playlists", refs)
        a.db.experienceDao().archive(LibraryRepairArchiveEntity("Gone", json.toString(), System.currentTimeMillis()))
        a.db.trackDao().deleteScanBatch(listOf("Gone"))
        val phone = a.repo.syncSnapshot(base.key)
        val draft = EchoSyncReconcile.draft(phone, base, EchoSyncBaseline(base, base))
        val wanted = EchoSyncReconcile.resolve(draft, null).second
        assertEquals(base.tracks, a.repo.protectHiddenSyncMembers(base, wanted).tracks)
        assertEquals(phone.tracks, a.repo.protectHiddenSyncMembers(phone, phone).tracks)
        a.backups.export(file, emptyMap())
        b.add(song("Gone"), song("Stay"))
        repeat(2) { b.importZip(file) }
        assertEquals(4, b.db.trackDao().getTrackById("Gone")?.localRating)
        assertEquals("Gone", b.db.playlistDao().getFavoriteTrackIds().single())
        assertEquals(listOf("Gone", "Stay", "Gone"), b.repo.exportBackupPlaylists().single().tracks.map { it.title })
    }

    @Test
    fun durationRoundingDoesNotCreateExtraOccurrences() = checkZip { a, _, _ ->
        a.add(song("T"), song("B"))
        val ids = listOf("T", "B", "T")
        val list = a.repo.createOrderedLocalPlaylist("Dupe", ids, preserveOccurrences = true)!!
        val phone = a.repo.syncSnapshot("android:" + list.id)
        val pc = phone.copy(tracks = phone.tracks.map { if (it.title == "T") it.copy(durationMs = 59999L) else it })
        val draft = EchoSyncReconcile.draft(phone, pc, null)
        for (choice in listOf(null, EchoSyncChoice.Merge)) {
            val desired = EchoSyncReconcile.resolve(draft, choice)
            assertEquals(phone.tracks, desired.first.tracks)
            assertEquals(pc.tracks, desired.second.tracks)
        }
        val receipt = a.repo.replaceSyncState(phone.revision, draft.phoneDesired)
        assertEquals(a.repo.syncSnapshot(phone.key).revision, receipt.revision)
        assertEquals(ids, a.db.playlistDao().getPlaylistTrackIds(list.id))
    }

    @Test
    fun inputLimitsApplyToEachDeviceAndOutputLimitAllowsChangingDirection() = checkZip { a, _, _ ->
        fun snapshot(prefix: String): JSONObject {
            val tracks = JSONArray()
            repeat(5001) {
                tracks.put(JSONObject().put("title", "$prefix$it").put("artist", "A").put("durationMs", 30000))
            }
            return JSONObject().put("key", "favorites").put("exists", true).put("revision", "rev")
                .put("name", "").put("tracks", tracks)
        }
        val api = EchoLocalSync(context, a.repo)
        val phone = snapshot("T")
        val input = JSONObject().put("phone", phone).put("pc", phone).put("peer", "size-test")
        suspend fun tooLarge() = JSONObject(api.call("plan", input.toString())).getBoolean("tooLarge")
        assertFalse(tooLarge())
        input.put("pc", snapshot("U"))
        assertTrue(tooLarge())
        input.put("choice", "Phone")
        assertFalse(tooLarge())
    }

    @Test
    fun pagedSyncAndTargetPickerIncludeOldestList() = checkZip { a, _, _ ->
        val dao = a.db.playlistDao()
        a.db.withTransaction {
            repeat(1001) {
                dao.upsertPlaylist(LibraryPlaylistEntity("local:$it:test", "List$it", "mediastore", null, 0, it.toLong()))
            }
        }
        val picker = LocalPlaylistMembers(a.db, a.repo)
        assertEquals(51, picker.targets(emptyList()).size)
        assertEquals("List0", picker.targets(emptyList(), "List0").single()["title"])
        assertEquals("List0", picker.targets(emptyList(), offset = 1000).single()["title"])
        val api = EchoLocalSync(context, a.repo)
        val keys = mutableSetOf<String>()
        var offset = 0
        do {
            val page = JSONObject(api.call("list", """{"offset":$offset,"limit":500}"""))
            val rows = page.getJSONArray("collections")
            for (i in 0 until rows.length()) assertTrue(keys.add(rows.getJSONObject(i).getString("key")))
            offset = page.optInt("nextOffset", -1)
        } while (offset >= 0)
        assertTrue("favorites" in keys)
        assertEquals(1002, keys.size)
    }

    @Test
    fun rejectedLateReadDoesNotHideTheNextChange() = checkZip { a, _, _ ->
        val sync = EchoLocalSync(context, a.repo)
        val phone = JSONObject(sync.call("snapshot", """{"key":"favorites"}"""))
        val change = JSONObject().put("title", "New").put("artist", "Band").put("durationMs", 60000)
        val pc = JSONObject(phone.toString()).put("revision", "after").put("tracks", JSONArray().put(change))
        val request = JSONObject().put("peer", java.util.UUID.randomUUID().toString()).put("pc", pc).put("phone", phone)
            .put("expectedPhoneRevision", phone.getString("revision")).put("expectedPcRevision", "before")
        val rejected = runCatching { sync.call("remember", request.toString()) }
        assertTrue(rejected.exceptionOrNull() is IllegalArgumentException)
        assertTrue(JSONObject(sync.call("plan", request.toString())).getBoolean("phoneChanged"))
    }
}
