package app.echo.platform

import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.LibraryHiddenTrackEntity
import app.echo.android.data.LibraryTrackEntity
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

class LocalBandCatalogTest {
    @Test fun bandRowsAndQueuePagesUseTheSameVisibleDistinctCredits() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val db = Room.inMemoryDatabaseBuilder(context, EchoLibraryDatabase::class.java).build()
        try {
            fun song(id: String, artist: String, owner: String = artist) = LibraryTrackEntity(
                id = id, contentUri = "content://test/$id", title = id, artist = artist,
                albumArtist = owner, album = "Album", artworkUri = if (id == "dual") "content://cover" else null,
                durationMs = 60000, trackNumber = 1, discNumber = 1, year = 2020, mimeType = "audio/flac",
                sizeBytes = 12000, dateModifiedSeconds = 1234, source = "saf",
                normalizedTitle = id, normalizedArtist = artist.lowercase(), normalizedAlbum = "album",
                normalizedAlbumArtist = owner.lowercase(),
            )
            db.trackDao().upsertScanBatch((1..50).map { song("a$it", "五月天") } + listOf(
                song("dual", "Mayday; 五月天", "Mayday"), song("owner", "Guest", "Mayday"),
                song("solo", "阿信"), song("hidden", "Mayday"),
                song("remote", "Mayday").copy(source = "remote"), song("other", "X&G"),
                song("ambiguous", "Kara"), song("group", "KARA"), song("on-album", "Guest", "KARA"),
            ))
            db.hiddenTrackDao().hide(listOf(LibraryHiddenTrackEntity("hidden", "", "", null, 1)))
            val bands = LocalBandCatalog(db)
            val names = listOf("五月天", "Ｍａｙｄａｙ", "Mayday")
            val groups = bands.groups(mapOf("may" to names, "xg" to listOf("XG")))
            val only = (groups["entries"] as List<*>).single() as Map<*, *>
            assertEquals("may", only["id"])
            assertEquals(52, only["count"])
            assertEquals("dual", only["coverId"])
            val first = bands.tracks(names, 1)
            val last = bands.tracks(names, 2)
            assertEquals(52, first.second)
            assertEquals(52, last.second)
            assertEquals(50, first.first.size)
            assertEquals(listOf("dual", "owner"), last.first.map { it.id })
            val conflicts = listOf("Kara")
            val kara = bands.groups(mapOf("group" to listOf("KARA")), conflicts)
            assertEquals(2, ((kara["entries"] as List<*>).single() as Map<*, *>)["count"])
            assertEquals(listOf("group", "on-album"),
                bands.tracks(listOf("KARA"), 1, conflicts).first.map { it.id })
            assertEquals("ambiguous", bands.tracks(listOf("Kara"), 1, conflicts).first.single().id)
        } finally {
            db.close()
        }
    }
}
