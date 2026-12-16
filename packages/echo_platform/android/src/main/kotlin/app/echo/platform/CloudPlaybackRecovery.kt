package app.echo.platform

import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException
import com.hierynomus.mserref.NtStatus
import com.hierynomus.mssmb2.SMBApiException
import java.io.EOFException
import java.io.FileNotFoundException
import java.io.IOException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import kotlinx.coroutines.TimeoutCancellationException

internal enum class CloudPlaybackFailure(val code: String) {
    Network("cloudPlaybackNetwork"), Authorization("cloudPlaybackAuthorization"),
    Missing("cloudPlaybackMissing"), Unavailable("cloudPlaybackUnavailable"),
}

/** Carry a public category through Media3 without attaching private URLs or credentials. */
internal class CloudPlaybackIOException(val failure: CloudPlaybackFailure) : IOException(failure.code)

@UnstableApi
internal fun cloudPlaybackFailure(error: Throwable?): CloudPlaybackFailure? =
    generateSequence(error) { it.cause }.take(12).firstNotNullOfOrNull { cause ->
        when (cause) {
            is CloudPlaybackIOException -> cause.failure
            is CloudFailure -> when (cause.code) {
                "accessDenied", "zconnectLoginRequired", "oneDriveAuthorization", "googleUnavailable" -> CloudPlaybackFailure.Authorization
                "folderMissing", "sourceMissing" -> CloudPlaybackFailure.Missing
                "network", "rateLimited" -> CloudPlaybackFailure.Network
                else -> null
            }
            is InvalidResponseCodeException -> when (cause.responseCode) {
                401, 403 -> CloudPlaybackFailure.Authorization
                404, 410 -> CloudPlaybackFailure.Missing
                408, 429, 502, 503, 504 -> CloudPlaybackFailure.Network
                else -> null
            }
            is SMBApiException -> when (cause.status) {
                NtStatus.STATUS_ACCESS_DENIED, NtStatus.STATUS_LOGON_FAILURE -> CloudPlaybackFailure.Authorization
                NtStatus.STATUS_NO_SUCH_FILE, NtStatus.STATUS_OBJECT_NAME_NOT_FOUND,
                NtStatus.STATUS_OBJECT_PATH_NOT_FOUND, NtStatus.STATUS_BAD_NETWORK_NAME -> CloudPlaybackFailure.Missing
                NtStatus.STATUS_NETWORK_NAME_DELETED, NtStatus.STATUS_IO_TIMEOUT -> CloudPlaybackFailure.Network
                else -> null
            }
            is SecurityException -> CloudPlaybackFailure.Authorization
            is FileNotFoundException -> CloudPlaybackFailure.Missing
            is SocketTimeoutException, is SocketException, is UnknownHostException,
            is TimeoutCancellationException, is EOFException -> CloudPlaybackFailure.Network
            else -> CloudPlaybackFailure.entries.firstOrNull { it.code == cause.message }
        }
    }

internal data class CloudRetryKey(val mediaId: String, val index: Int, val revision: Long)

internal data class CloudRetryPoint(val key: CloudRetryKey, val positionMs: Long, val seekable: Boolean) {
    fun resumePosition(current: CloudRetryKey): Long? =
        (if (seekable) positionMs.coerceAtLeast(0) else 0L).takeIf { key == current }
}
