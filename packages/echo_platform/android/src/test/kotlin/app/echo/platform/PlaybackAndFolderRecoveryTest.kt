package app.echo.platform

import androidx.media3.common.util.UnstableApi
import java.io.IOException
import java.net.SocketTimeoutException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@UnstableApi
class PlaybackAndFolderRecoveryTest {
    @Test fun directoryPathsKeepNestedDiscsWithinTheExactOldRoot() {
        assertEquals("CD 2/song.flac", folderRepairRelativePath("Music/Old", "Music/Old/CD 2/", "song.flac"))
        assertEquals("song.flac", folderRepairRelativePath("Music/Old/", "Music/Old/", "song.flac"))
        assertNull(folderRepairRelativePath("Music/Old", "Music/Older/CD 2/", "song.flac"))
        assertNull(folderRepairRelativePath("Music/Old", "Music/Old/../Elsewhere", "song.flac"))
        assertNull(folderRepairRelativePath("Music/Old", "Music/Old", "../song.flac"))
    }

    @Test fun cloudErrorsRetainOnlyTheirPublicCategory() {
        val failure = cloudPlaybackFailure(IOException("private address", SocketTimeoutException("private endpoint")))
        assertEquals(CloudPlaybackFailure.Network, failure)
        assertEquals(CloudPlaybackFailure.Authorization, cloudPlaybackFailure(CloudFailure("zconnectLoginRequired")))
        assertEquals(CloudPlaybackFailure.Missing, cloudPlaybackFailure(CloudFailure("folderMissing")))
        val safe = CloudPlaybackIOException(checkNotNull(failure))
        assertEquals("cloudPlaybackNetwork", safe.message)
        assertNull(safe.cause)
    }

    @Test fun aRetryUsesTheSameOccurrenceAndResetsAnUnseekableSource() {
        val key = CloudRetryKey("cloud:track", 1, 5)
        val point = CloudRetryPoint(key, 12_500, seekable = true)
        assertEquals(12_500L, point.resumePosition(key))
        assertEquals(0L, point.copy(seekable = false).resumePosition(key))
        assertNull(point.resumePosition(key.copy(index = 2)))
        assertNull(point.resumePosition(key.copy(revision = 6)))
    }
}
