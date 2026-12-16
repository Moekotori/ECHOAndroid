package app.echo.platform

import android.content.Context
import android.net.Uri
import app.echo.android.data.EchoDiagnosticRecorder
import app.echo.android.playback.EchoPlaybackProcessRuntime
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The opt-in diagnostic capture reused from ECHOAndroid: playback and output events as enums and
 * numbers, four bounded segments, stopped automatically after 24 hours. One recorder per process,
 * because playback reports into a process-wide sink.
 */
internal object MobileDiagnosticCapture {
    @Volatile private var recorder: EchoDiagnosticRecorder? = null

    private fun get(context: Context): EchoDiagnosticRecorder = recorder ?: synchronized(this) {
        recorder ?: context.applicationContext.let { app ->
            val version = runCatching { app.packageManager.getPackageInfo(app.packageName, 0).versionName }
                .getOrNull().orEmpty()
            EchoDiagnosticRecorder(app, EchoPlaybackProcessRuntime.scope, version).also { recorder = it }
        }
    }

    fun enabled(context: Context) = get(context).enabled.value

    fun setEnabled(context: Context, enabled: Boolean): Boolean {
        val capture = get(context)
        if (enabled) capture.start() else capture.stop()
        return capture.enabled.value
    }

    /** Writes the capture as a zip to a document the user just created. */
    suspend fun export(context: Context, destination: Uri) = withContext(Dispatchers.IO) {
        val output = context.contentResolver.openOutputStream(destination)
            ?: throw LibraryFailure("writeFailed", "The diagnostic capture could not be saved")
        output.use { get(context).export(it) }
    }

    suspend fun clear(context: Context) = get(context).clear()
}
