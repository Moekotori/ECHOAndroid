package app.echo.platform

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import com.google.android.gms.common.api.ApiException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.TimeoutCancellationException

internal class EchoCloudChannel(
    private val library: MobileCloudLibrary,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    private val activity: () -> Activity?,
) : MethodChannel.MethodCallHandler {
    private val methods = MethodChannel(messenger, "app.echo.platform/cloud")
    private var treeApproval: CompletableDeferred<Uri>? = null
    private var approval: CompletableDeferred<Intent>? = null
    private var zconnectApproval: CompletableDeferred<Unit>? = null

    init {
        methods.setMethodCallHandler(this)
    }

    fun close() {
        methods.setMethodCallHandler(null)
        detachActivity()
    }

    fun detachActivity() {
        approval?.completeExceptionally(CloudFailure("cancelled"))
        treeApproval?.completeExceptionally(CloudFailure("cancelled"))
        zconnectApproval?.completeExceptionally(CloudFailure("cancelled"))
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request == treeRequest) {
            val pending = treeApproval ?: return false
            val uri = data?.data
            if (code == Activity.RESULT_OK && uri != null) pending.complete(uri)
            else pending.completeExceptionally(CloudFailure("cancelled"))
            return true
        }
        if (request != googleRequest) return false
        val pending = approval ?: return false
        if (code == Activity.RESULT_OK && data != null) pending.complete(data)
        else pending.completeExceptionally(CloudFailure("cancelled"))
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method !in setOf("sources", "testWebDav", "saveWebDav", "connect", "browse", "remove",
                "saveNavidrome", "testNavidrome", "navidromeFolders", "navidromePage", "navidromeChange",
                "navidromeLyrics", "navidromeArtwork", "navidromeSettings", "navidromeAccount", "navidromeOffline", "navidromeResolveReport",
                "navidromeOfflineLocation", "navidromeOfflineGroup", "navidromeOfflinePolicy", "navidromeZConnect",
                "testMedia", "saveMedia", "testSmb", "saveSmb", "mountTree", "cloudIndexStatus", "cloudIndexedTracks")) {
            result.notImplemented()
            return
        }
        scope.launch {
            try {
                val data = withContext(Dispatchers.IO) {
                    when (call.method) {
                        "sources" -> library.sources()
                        "testWebDav", "saveWebDav" -> library.webDav(
                            kind = call.text("kind"),
                            address = call.text("address"),
                            username = call.text("username"),
                            password = call.text("password"),
                            save = call.method == "saveWebDav",
                        )
                        "testSmb", "saveSmb" -> library.saveSmb(
                            call.text("address"), call.text("username"), call.text("password"), call.method == "saveSmb",
                        )
                        "mountTree" -> library.saveTree(chooseTree())
                        "testMedia", "saveMedia" -> library.saveMedia(
                            call.text("kind"), call.text("address"), call.text("username"), call.text("password"), call.method == "saveMedia",
                        )
                        "testNavidrome", "saveNavidrome" -> library.saveNavidrome(
                            call.text("address"), call.text("username"), call.text("password"), call.method == "saveNavidrome",
                            call.argument<Boolean>("apiKey") == true,
                        )
                        "navidromeFolders" -> library.navidrome(call.text("id")).folders()
                        "navidromePage" -> {
                            val id = call.text("id")
                            val view = call.text("view")
                            if (view == "offline" || view == "offlineGroup") library.offlinePage(id,
                                call.argument<Int>("offset") ?: 0, if (view == "offlineGroup") call.text("key") else null,
                                if (view == "offlineGroup" && call.argument<Boolean>("queue") == true) MobileNavidrome.playbackQueueLimit else 60,
                                call.argument<String>("query").orEmpty())
                            else library.navidrome(id).page(
                                id, view, call.argument("key"), call.argument("folder"),
                                call.argument<String>("query").orEmpty(), call.argument<Int>("offset") ?: 0,
                                call.argument<String>("sort") ?: "alphabeticalByName",
                                call.argument<Int>("queueIndex"),
                            )
                        }
                        "navidromeChange" -> library.navidrome(call.text("id")).change(
                            call.text("action"), call.argument("key"), call.argument("name"),
                            call.argument("song"), call.argument("index"), call.argument("kind"),
                            call.argument("rating"), call.argument<Number>("position")?.toLong(),
                            call.argument("comment"), call.argument("public"), call.argument("stream"), call.argument("homepage"),
                            call.argument("destination"), call.argument("editRevision"),
                        ).also {
                            if (call.argument<String>("kind") == "song" && call.text("action") in setOf("star", "unstar")) {
                                library.scheduleOfflineFavorites(call.text("id"))
                            }
                        }
                        "navidromeAccount" -> {
                            val id = call.text("id")
                            val view = call.text("view")
                            val offset = call.argument<Int>("offset") ?: 0
                            if (view == "reports") library.reportPage(id, offset)
                            else library.navidrome(id).account(id, view, offset)
                        }
                        "navidromeResolveReport" -> library.resolveReport(call.text("id"), call.text("key"), call.argument<Boolean>("retry") == true)
                        "navidromeOffline" -> library.setOffline(call.text("id"), call.text("key"), call.argument<Boolean>("download") == true)
                        "navidromeOfflinePolicy" -> library.offlinePolicy(call.text("id"),
                            call.argument<Boolean>("wifiOnly"), call.argument<Boolean>("favorites"))
                        "navidromeOfflineGroup" -> library.offlineGroup(call.text("id"), call.text("command"), call.text("key"),
                            call.argument("kind"), call.argument("title"))
                        "navidromeOfflineLocation" -> {
                            val id = call.text("id")
                            when (call.argument<String>("command")) {
                                "choose" -> library.setOfflineLocation(id, chooseTree(writable = true))
                                "private" -> library.setOfflineLocation(id, null)
                            }
                            library.offlineLocation(id)
                        }
                        "navidromeZConnect" -> authorizeZConnect(call)
                        "navidromeLyrics" -> library.navidromeLyrics(
                            call.text("id"), call.text("key"), call.argument<String>("artist").orEmpty(), call.argument<String>("title").orEmpty(),
                        )
                        "navidromeArtwork" -> library.artwork(
                            call.text("id"), call.text("key"), call.argument<Int>("size") ?: 128,
                        )
                        "navidromeSettings" -> library.navidromeSettings(
                            call.text("id"), requireNotNull(call.argument<Int>("bitRate")), call.argument<Boolean>("scrobble") == true,
                        )
                        "connect" -> library.connect(call.text("kind"), ::openBrowser, ::approveGoogle)
                        "browse" -> library.browse(
                            call.text("id"), call.argument("folder"), call.argument("cursor"),
                        ).toChannel(call.text("id"))
                        "cloudIndexStatus" -> library.indexStatus(call.text("id"), call.argument("command"))
                        "cloudIndexedTracks" -> library.indexedTracks(
                            call.text("id"), call.argument<String>("query").orEmpty(), call.argument<Int>("offset") ?: 0,
                        )
                        else -> library.remove(call.text("id"))
                    }
                }
                result.success(data.takeUnless { it is Unit })
            } catch (_: TimeoutCancellationException) {
                result.error("cancelled", null, null)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                val code = when (failure) {
                    is CloudFailure -> failure.code
                    is ApiException -> if (failure.statusCode == 10) "googleConfiguration" else "accessDenied"
                    is IllegalArgumentException -> "invalidInput"
                    else -> if (call.method == "connect" && call.argument<String>("kind") == "oneDrive") {
                        "oneDriveAuthorization"
                    } else "cloudUnavailable"
                }
                result.error(code, null, null)
            }
        }
    }

    private suspend fun openBrowser(address: String) = withContext(Dispatchers.Main) {
        val host = activity() ?: throw CloudFailure("cancelled")
        host.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address)))
    }

    @Suppress("DEPRECATION")
    private suspend fun approveGoogle(intent: PendingIntent): Intent = withContext(Dispatchers.Main) {
        val host = activity() ?: throw CloudFailure("cancelled")
        if (approval != null) throw CloudFailure("authorizationBusy")
        val pending = CompletableDeferred<Intent>()
        approval = pending
        try {
            host.startIntentSenderForResult(intent.intentSender, googleRequest, null, 0, 0, 0)
            withTimeout(180_000) { pending.await() }
        } finally {
            approval = null
        }
    }

    @Suppress("DEPRECATION")
    private suspend fun chooseTree(writable: Boolean = false): Uri = withContext(Dispatchers.Main) {
        val host = activity() ?: throw CloudFailure("cancelled")
        if (treeApproval != null) throw CloudFailure("authorizationBusy")
        val pending = CompletableDeferred<Uri>()
        treeApproval = pending
        try {
            val access = Intent.FLAG_GRANT_READ_URI_PERMISSION or if (writable) Intent.FLAG_GRANT_WRITE_URI_PERMISSION else 0
            host.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                .addFlags(access or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION), treeRequest)
            val uri = withTimeout(180_000) { pending.await() }
            try {
                host.contentResolver.takePersistableUriPermission(uri, access)
            } catch (error: SecurityException) {
                throw CloudFailure(if (writable) "navidromeOfflineFolder" else "accessDenied")
            }
            uri
        } finally {
            treeApproval = null
        }
    }

    private suspend fun authorizeZConnect(call: MethodCall) = withContext(Dispatchers.Main) {
        val host = activity() ?: throw CloudFailure("cancelled")
        if (zconnectApproval != null) throw CloudFailure("authorizationBusy")
        val completion = CompletableDeferred<Unit>()
        zconnectApproval = completion
        try {
            NavidromeZConnect.login(host, call.text("address"), call.text("title"), call.text("done"), call.text("cancel"), completion)
        } finally {
            zconnectApproval = null
        }
    }

    private fun MethodCall.text(key: String): String = requireNotNull(argument(key))

    private companion object {
        const val googleRequest = 48317
        const val treeRequest = 48318
    }
}
