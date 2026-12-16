package app.echo.platform

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import app.echo.android.data.update.GithubUpdate
import app.echo.android.data.update.GithubUpdateRepository
import app.echo.android.model.update.GithubUpdateSource
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

class EchoUpdateFileProvider : FileProvider()

@Suppress("DEPRECATION")
internal class EchoAppUpdates(
    private val context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
    private val activity: () -> Activity?,
) {
    private val repository = GithubUpdateRepository(context)
    private val channel = MethodChannel(messenger, "app.echo.platform/updates")
    private var release: GithubUpdate? = null
    private var verifiedApk: File? = null
    private var busy = false
    private val supported get() = context.packageName == "app.echo.android"

    init {
        channel.setMethodCallHandler { call, result ->
            if (busy) {
                result.error("busy", null, null)
                return@setMethodCallHandler
            }
            busy = true
            // Flutter settings own the chosen source; unknown ids fall back to GitHub.
            call.argument<String>("source")?.let { repository.source = GithubUpdateSource.fromId(it) }
            scope.launch {
                try {
                    when (call.method) {
                        "check" -> {
                            if (!supported) {
                                result.error("unsupported", null, null)
                                return@launch
                            }
                            val installed = context.packageManager.getPackageInfo(context.packageName, 0)
                            verifiedApk = null
                            release = null
                            release = repository.check(code(installed), call.argument<Boolean>("manual") == true)
                            result.success(release?.let {
                                mapOf("version" to it.versionName, "notes" to it.notes, "size" to it.size)
                            })
                        }
                        "download" -> {
                            val update = checkNotNull(release)
                            verifiedApk = null
                            val file = repository.download(update) { percent ->
                                scope.launch { channel.invokeMethod("progress", percent) }
                            }
                            try {
                                withContext(Dispatchers.IO) { verifyArchive(file, update) }
                            } catch (e: Exception) {
                                file.delete()
                                throw e
                            }
                            verifiedApk = file
                            result.success(null)
                        }
                        "install" -> result.success(install(checkNotNull(verifiedApk)))
                        else -> result.notImplemented()
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    result.error(if (call.method == "download" && e is IllegalArgumentException) "verification" else call.method, null, null)
                } finally {
                    busy = false
                }
            }
        }
    }

    private fun code(info: PackageInfo) =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    private fun verifyArchive(file: File, update: GithubUpdate) {
        val pm = context.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val incoming = requireNotNull(pm.getPackageArchiveInfo(file.path, flags))
        val current = pm.getPackageInfo(context.packageName, flags)
        require(incoming.packageName == current.packageName && code(incoming) == update.versionCode && code(incoming) > code(current))
        fun signers(info: PackageInfo) =
            if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures
        val expected = signers(current)
        require(!expected.isNullOrEmpty() && signers(incoming)?.toSet() == expected.toSet())
    }

    private fun install(file: File): Boolean {
        val host = checkNotNull(activity())
        if (!context.packageManager.canRequestPackageInstalls()) {
            host.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
            return false
        }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", file)
        host.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return true
    }

    fun close() {
        channel.setMethodCallHandler(null)
        repository.cancelPendingRequests()
    }
}
