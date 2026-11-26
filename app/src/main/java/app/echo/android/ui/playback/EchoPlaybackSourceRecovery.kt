package app.echo.android.ui.playback

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import app.echo.android.audioPermissionName
import app.echo.android.model.playback.EchoAudioErrorKind
import app.echo.android.model.playback.EchoLinkPlaybackUri
import app.echo.android.model.playback.EchoTrackRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun rememberPlaybackSourceRecovery(
    onOpenLocalLibrary: () -> Unit,
    onOpenRemoteSources: () -> Unit,
    onOpenEchoLink: () -> Unit,
    onAuthorized: (String) -> Unit,
): (EchoAudioErrorKind, EchoTrackRef?) -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var retryAfterPermission by rememberSaveable { mutableStateOf<String?>(null) }
    var expectedFolder by rememberSaveable { mutableStateOf<String?>(null) }
    val requestAudio = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val entry = retryAfterPermission
        retryAfterPermission = null
        if (granted && entry != null) onAuthorized(entry)
    }
    val requestFolder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { selected ->
        val entry = retryAfterPermission
        val expected = expectedFolder?.let(Uri::parse)
        expectedFolder = null
        retryAfterPermission = null
        if (selected == null || expected == null || selected.playbackTreeUri() != expected) return@rememberLauncherForActivityResult
        scope.launch {
            val granted = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.takePersistableUriPermission(selected, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }.isSuccess
            }
            if (granted && entry != null) onAuthorized(entry)
        }
    }
    return { kind, track ->
        val uri = track?.uri?.let(Uri::parse)
        val entry = track?.queueContext?.entryId
        val permission = audioPermissionName()
        when {
            uri != null && kind == EchoAudioErrorKind.PermissionDenied && uri.scheme == "content" -> {
                val folder = uri.playbackTreeUri()
                when {
                    folder != null -> {
                        retryAfterPermission = entry
                        expectedFolder = folder.toString()
                        requestFolder.launch(folder)
                    }
                    uri.authority == "media" && ContextCompat.checkSelfPermission(context, permission) != PackageManager.PERMISSION_GRANTED -> {
                        retryAfterPermission = entry
                        requestAudio.launch(permission)
                    }
                    uri.authority == "media" -> context.startActivity(Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null),
                    ))
                    else -> onOpenLocalLibrary()
                }
            }
            uri?.scheme == "content" || uri?.scheme == "file" -> onOpenLocalLibrary()
            track != null && EchoLinkPlaybackUri.requiresStreamResolve(track.id, track.uri) -> onOpenEchoLink()
            else -> onOpenRemoteSources()
        }
    }
}

private fun Uri.playbackTreeUri(): Uri? {
    val provider = authority ?: return null
    if (!DocumentsContract.isTreeUri(this)) return null
    return DocumentsContract.buildTreeDocumentUri(provider, DocumentsContract.getTreeDocumentId(this))
}
