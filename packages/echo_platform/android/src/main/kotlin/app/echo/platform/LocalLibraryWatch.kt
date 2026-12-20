package app.echo.platform

import android.content.Context
import android.database.ContentObserver
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import app.echo.android.data.LibraryFolderWatchPolicy
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Coalesces MediaStore changes and periodically refreshes granted document trees while visible. */
internal class LocalLibraryWatch(
    private val context: Context,
    private val scope: CoroutineScope,
    private val refresh: suspend (Boolean) -> Unit,
) {
    private val resolver = context.contentResolver
    private var active = false
    private var mediaChanged = false
    private var pending = false
    private var worker: Job? = null
    private var timer: Job? = null
    private val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) = schedule(media = true)
    }

    fun setActive(value: Boolean) {
        if (active == value) return
        active = value
        if (value) {
            val collections = buildSet {
                add(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI)
                if (Build.VERSION.SDK_INT >= 29) {
                    runCatching { MediaStore.getExternalVolumeNames(context) }.getOrDefault(emptySet()).forEach { volume ->
                        add(MediaStore.Audio.Media.getContentUri(volume))
                    }
                }
            }
            collections.forEach { uri ->
                runCatching { resolver.registerContentObserver(uri, true, observer) }
            }
            schedule(media = true)
            timer = scope.launch {
                while (isActive) {
                    delay(LibraryFolderWatchPolicy.LightweightAutoRescanMinIntervalMs)
                    schedule(media = false)
                }
            }
        } else {
            runCatching { resolver.unregisterContentObserver(observer) }
            timer?.cancel()
            worker?.cancel()
            timer = null
            worker = null
            pending = false
            mediaChanged = false
        }
    }

    private fun schedule(media: Boolean) {
        if (!active) return
        pending = true
        mediaChanged = mediaChanged || media
        if (worker?.isActive == true) return
        worker = scope.launch {
            while (pending) {
                delay(LibraryFolderWatchPolicy.ForegroundDebounceMs)
                val includeMedia = mediaChanged
                pending = false
                mediaChanged = false
                try {
                    refresh(includeMedia)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    // A provider can disappear while scanning. This does not stop later refreshes.
                }
            }
        }
    }
}
