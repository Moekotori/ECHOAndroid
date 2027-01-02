package app.echo.platform

import androidx.room.Room
import androidx.room.withTransaction
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoSharedLocalCatalog
import app.echo.android.data.LibraryPlaylistEntity
import app.echo.android.data.LibraryPlaylistTrackEntity
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.localBrowsePage
import app.echo.android.data.localSearchWindow
import app.echo.android.model.connect.EchoPhoneCatalogQuery
import app.echo.android.model.library.LibraryTrackFilter
import app.echo.android.model.library.LibraryTrackSortMode
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

class LargeLibraryTest {
    @Test fun scanBatchesSearchAndCatalogPagesAgree() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val db = Room.inMemoryDatabaseBuilder(context, EchoLibraryDatabase::class.java).build()
        try {
            val dao = db.trackDao()
            val songs = List(1003) { i ->
                val id = i.toString().padStart(4, '0')
                val artist = "Artist " + (i % 103).toString().padStart(3, '0')
                LibraryTrackEntity(
                    id = id, contentUri = "content://test/$id", title = "Song $id", artist = artist,
                    album = artist, albumKey = artist, albumArtist = artist, artworkUri = "content://cover/$id",
                    durationMs = 60000, trackNumber = 1, discNumber = 1, year = 2020, mimeType = "audio/flac",
                    sizeBytes = 12000, dateModifiedSeconds = 1234, source = "saf",
                    normalizedTitle = "song $id", normalizedAlbum = artist.lowercase(),
                    artistKey = artist.lowercase(), normalizedArtist = artist.lowercase(),
                    normalizedAlbumArtist = artist.lowercase(),
                    metadataEditedAtEpochMs = if (i % 400 == 0) 42L else null,
                )
            }
            for (batch in songs.chunked(500)) dao.upsertScanBatch(batch)
            val edited = songs.map { it.id }.chunked(400).flatMap { dao.editedScanRowsById(it) }
            assertEquals(listOf("0000", "0400", "0800"), edited.map { it.id }.sorted())
            val (tail, count) = db.localBrowsePage(
                "", 1000, 200, LibraryTrackSortMode.Title, LibraryTrackFilter(), knownCount = 5000,
            )
            assertEquals(1003, count)
            assertEquals(songs.takeLast(3).map { it.id }, tail.map { it.id })
            assertEquals("1002", db.localSearchWindow("1002", 0, 4).single().id)
            assertEquals(3, dao.listAlbumsForBrowse(limit = 50, offset = 100).size)
            assertEquals(9, dao.getAlbumSummary("Artist 102")?.trackCount)
            val artists = LocalFolderCatalog(db).groups("artists", 3, "Artist", "name", false, null)
            assertEquals(103, artists["total"])
            val rows = artists["entries"] as List<*>
            assertEquals(listOf("Artist 100", "Artist 101", "Artist 102"), rows.map { (it as Map<*, *>)["title"] })
            assertEquals(9, (rows.last() as Map<*, *>)["count"])
            db.withTransaction {
                repeat(53) { n ->
                    val id = "playlist-" + n.toString().padStart(2, '0')
                    db.playlistDao().replacePlaylist(
                        LibraryPlaylistEntity(id, id, "saf", null, 2, n.toLong()),
                        listOf(0, 1).map { LibraryPlaylistTrackEntity(id, songs[n].id, it) },
                    )
                }
            }
            val lists = EchoSharedLocalCatalog(db).mobilePlaylists(
                EchoPhoneCatalogQuery("playlists", 2, "", null, null), "name", false,
            )
            assertEquals(53, lists.total)
            assertEquals(listOf("playlist-50", "playlist-51", "playlist-52"), lists.entries.map { it.id })
            assertEquals(listOf(2, 2, 2), lists.entries.map { it.count })
        } finally {
            db.close()
        }
    }
}
