package app.echo.android.data

import android.content.ContentResolver
import android.database.Cursor
import android.net.Uri
import android.os.CancellationSignal
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resumeWithException

/** The scanner runs on I/O. Relay cancellation while a provider is still opening its cursor. */
internal suspend fun ContentResolver.queryForLibraryScan(
    uri: Uri,
    projection: Array<String>,
    selection: String?,
    selectionArgs: Array<String>?,
    sortOrder: String?,
): Cursor? = suspendCancellableCoroutine { continuation ->
    val signal = CancellationSignal()
    continuation.invokeOnCancellation { signal.cancel() }
    val cursor = try {
        query(uri, projection, selection, selectionArgs, sortOrder, signal)
    } catch (error: Exception) {
        continuation.resumeWithException(error)
        return@suspendCancellableCoroutine
    }
    continuation.resume(cursor) { _, discarded, _ -> discarded?.close() }
}
