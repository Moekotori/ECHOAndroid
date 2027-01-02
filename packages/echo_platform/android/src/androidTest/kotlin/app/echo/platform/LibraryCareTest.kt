package app.echo.platform

import android.content.Context
import android.content.ContextWrapper
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import app.echo.android.data.DocumentTreeTrackScanner
import app.echo.android.data.EchoLibraryDatabase
import app.echo.android.data.EchoLibraryRepository
import app.echo.android.data.LibraryTrackEntity
import app.echo.android.data.MediaStoreTrackScanner
import app.echo.android.data.addTracksToPlaylist
import app.echo.android.lyrics.EchoLyricsJson
import app.echo.android.lyrics.EchoLyricsParser
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.util.UUID

class LibraryCareTest {
    @Test fun migrationsAndMembership() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val folder = File(app.cacheDir,"care-${UUID.randomUUID()}").apply { mkdirs() }
        val context = object: ContextWrapper(app) {
            override fun getApplicationContext(): Context = this
            override fun getDatabasePath(name: String): File = File(folder,name)
        }
        // Recreate the immediately preceding layout in a test-only directory.
        val seed = Room.databaseBuilder(context,EchoLibraryDatabase::class.java,"echo-library.db").build()
        val seedDb = seed.openHelper.writableDatabase
        seedDb.execSQL("INSERT INTO mobile_playlist_layout VALUES('legacy','fixture',1)")
        for (name in listOf("subscriptions","subscription_songs","subscription_members")) {
            seedDb.execSQL("DROP TABLE mobile_$name")
        }
        seedDb.version=37
        seed.close()

        val db = Room.databaseBuilder(context,EchoLibraryDatabase::class.java,"echo-library.db")
            .addMigrations(EchoLibraryDatabase.Migration37To38)
            .addCallback(EchoLibraryDatabase.SubscriptionTriggers).build()
        assertEquals(38,db.openHelper.writableDatabase.version)
        assertTrue(db.openHelper.writableDatabase.query("SELECT folder FROM mobile_playlist_layout WHERE playlistId='legacy'").use {
            it.moveToFirst() && it.getString(0)=="fixture"
        })
        val repo=EchoLibraryRepository(db,MediaStoreTrackScanner(context),DocumentTreeTrackScanner(context.contentResolver),appContext=context)
        fun song(id:String)=LibraryTrackEntity(
            id="fixture-$id",contentUri="content://fixture/$id",title="Song $id",artist="Echo",
            album=null,albumArtist=null,artworkUri=null,durationMs=60000,
            trackNumber=null,discNumber=null,year=null,mimeType="audio/mpeg",sizeBytes=2000,dateModifiedSeconds=100,
        )
        val data = listOf("A","B","C","D","E","F").map(::song)
        db.trackDao().upsertBatchWithFts(data)
        val (a,b,c,d,e)=data.map { it.id }
        val playlist=checkNotNull(repo.createLocalPlaylist("Care tests")).id
        repo.addTracksToPlaylist(playlist,listOf(a))
        val history=PlaylistHistory(db)
        val subs=PlaylistSubscriptions(db,repo,history)
        suspend fun items()=db.playlistDao().getPlaylistTrackIds(playlist).toSet()
        suspend fun run(action:String, args:Map<String,Any> = emptyMap()):List<Map<String,Any>> {
            @Suppress("UNCHECKED_CAST")
            return subs.call(args+mapOf("action" to action,"playlistId" to playlist)) as List<Map<String,Any>>
        }
        suspend fun source(id:String)=run("list").single { it["sourceId"]==id }
        suspend fun apply(id:String, ids:List<String>,full:Boolean=true,missed:Int=0) =
            run("apply",source(id)+mapOf("trackIds" to ids,"complete" to full,"missed" to missed))
        for(id in listOf("one","two"))run("add",mapOf("sourceId" to id,"label" to id,"kind" to "folder","account" to ""))
        val stale = source("two")
        apply("one",listOf(a,b,c,c))
        assertEquals(setOf(a,b,c),items())
        assertEquals(3,db.playlistDao().getPlaylistTrackIds(playlist).size)
        assertTrue(runCatching {run("apply",stale+mapOf("trackIds" to listOf(e),"complete" to true,"missed" to 0))}.isFailure)
        apply("two",listOf(c,d))
        apply("one",emptyList(),false)
        assertEquals(setOf(a,b,c,d),items())
        apply("one",emptyList(),true,1)
        assertTrue(b in items())
        apply("one",emptyList())
        assertEquals(setOf(a,c,d),items())
        val event=history.list().first()
        assertEquals("subscription",event["reason"])
        val before=history.list().size
        apply("one",emptyList())
        assertEquals(before,history.list().size)
        assertTrue(repo.removeTrackFromLocalPlaylist(playlist,c))
        apply("two",listOf(c,d,e))
        assertEquals(setOf(a,d,e),items())
        assertEquals(1,source("two")["kept"])
        apply("two",listOf(d,e))
        apply("two",listOf(c,d,e))
        assertFalse(c in items())
        assertEquals(1,source("two")["kept"])
        assertTrue(repo.removeTrackFromLocalPlaylist(playlist,e))
        repo.addTracksToPlaylist(playlist,listOf(e))
        apply("two",emptyList())
        assertEquals(setOf(a,e),items())
        val undo=history.list().first().getValue("event") as Long
        history.restore(undo,null)
        assertEquals(setOf(a,d,e),items())
        apply("one",listOf(b))
        run("detach",source("one"))
        assertTrue(b in items())
        assertEquals(1,run("list").size)
        val refs=listOf(mapOf("title" to "Song A","artist" to "Echo","durationMs" to 60100),
            mapOf("title" to "Song B","artist" to "Echo","durationMs" to 82000))
        assertEquals(listOf(a,null),subs.call(mapOf("action" to "match","tracks" to refs)))

        val lyrics=LocalTrackLyrics(context) { null }
        val care=LibraryCare(repo,lyrics)
        val row=db.trackDao().getTrackById(a)!!
        val preview=care.inspect(row,true)
        val token=preview.getValue("revision") as String
        val lyricToken=preview.getValue("lyricsRevision") as String
        assertTrue(care.apply(row,token,mapOf("album" to "Fixture","artist" to "No change","year" to 2020)))
        val updated=db.trackDao().getTrackById(a)!!
        assertEquals("Fixture",updated.album)
        assertEquals(lyricToken,care.inspect(updated,true)["lyricsRevision"])
        assertEquals("Echo",updated.artist)
        assertTrue(runCatching{care.apply(updated,token,mapOf("album" to "Stale"))}.isFailure)
        assertTrue(care.inspect(updated,false)["edited"]==true)
        val lrc="[00:01.000]Alpha\n[00:02.000]Beta"
        val document=EchoLyricsJson.encode(EchoLyricsParser.parse(lrc))
        assertTrue(runCatching { care.apply(updated.copy(sizeBytes=100),lyricToken,mapOf("lyrics" to document)) }.isFailure)
        assertTrue(care.apply(updated,lyricToken,mapOf("lyrics" to document)))
        assertTrue(runCatching { care.apply(updated,lyricToken,mapOf("lyrics" to document)) }.isFailure)
        lyrics.restorePrevious(a)
        lyrics.saveSelection(row,lrc,"a.lrc")
        lyrics.setOffset(a,420)
        assertTrue(runCatching { lyrics.saveSelection(row,lrc,"b.lrc",edited=true,onlyMissing=true) }.isFailure)
        lyrics.saveSelection(row,"[00:03.000]Gamma","a.lrc",edited=true,aligned=true,expectedOffset=420)
        assertEquals(0L,lyrics.personalOffset(a))
        lyrics.restorePrevious(a)
        assertEquals(420L,lyrics.personalOffset(a))
        assertEquals("Alpha",lyrics.selectedForSharing(a)?.lines?.first()?.text)
        lyrics.clearSelection(a)
        lyrics.setOffset(a,0)
        db.close()
        Unit
    }
}
