package app.echo.platform

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalArtworkTest {
    @Test fun siblingNamesPreserveTheWholeSongName() {
        val names = localArtworkNames("落在生命里的光 - 尹昔眠.mp3")
        assertTrue("落在生命里的光 - 尹昔眠.jpg" in names)
        assertTrue("落在生命里的光 - 尹昔眠.mp3.png" in names)
        assertFalse("落在生命里的光.jpg" in names)
        assertTrue("song.2.webp" in localArtworkNames("song.2.flac"))
        assertTrue(localArtworkNames("../other.mp3").isEmpty())
        assertTrue(localArtworkNames(null).isEmpty())
    }

    @Test fun sameFolderOrDescendantMustBelongToTheGrantedStorageVolume() {
        assertTrue(isArtworkFolder("primary:Download/catMusic", "primary:Download/catMusic"))
        assertTrue(isArtworkFolder("ABCD-0123:Music", "abcd-0123:Music/Album"))
        assertFalse(isArtworkFolder("primary:Music", "ABCD-0123:Music"))
        assertFalse(isArtworkFolder("primary:Music", "primary:Music2"))
        assertFalse(isArtworkFolder("primary:Music", "primary:Music/../Download"))
    }
}
