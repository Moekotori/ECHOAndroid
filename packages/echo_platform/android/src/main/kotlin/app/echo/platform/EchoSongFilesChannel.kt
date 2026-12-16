package app.echo.platform

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.Closeable
import java.util.UUID

internal class EchoSongFilesChannel(context: Context, library: LocalLibrary, messenger: BinaryMessenger,
    private val scope: CoroutineScope) {
    private val channel = MethodChannel(messenger, "app.echo.platform/link/song-files")
    private val files = EchoSongFiles(context, library)
    private val offline = OfflineAudioIndex(context)
    private val handles = mutableMapOf<String, Closeable>()
    private val lock = Mutex()
    @Volatile private var closed = false

    init {
        scope.launch(Dispatchers.IO) { runCatching { files.recoverInterrupted() } }
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("openTrack", "begin", "read", "write", "commit", "close")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            scope.launch {
                try {
                    val value = withContext(Dispatchers.IO) {
                        lock.withLock {
                            check(!closed)
                            val id = call.argument<String>("id")
                            when (call.method) {
                                "openTrack" -> {
                                    requireCapacity()
                                    val source = files.openTrack(requireNotNull(call.argument<String>("trackId")))
                                    val key = record(source)
                                    mapOf("id" to key, "name" to source.name, "size" to source.size)
                                }
                                "begin" -> {
                                    requireCapacity()
                                    val name = requireNotNull(call.argument<String>("name"))
                                    val size = requireNotNull(call.argument<Number>("size")).toLong()
                                    record(files.begin(name, size, call.argument<Boolean>("downloads") == true))
                                }
                                "read" -> (handles[id] as SongSource).read()
                                "write" -> (handles[id] as PendingSong).write(requireNotNull(call.argument<ByteArray>("bytes")))
                                "commit" -> {
                                    val song = handles.remove(id) as PendingSong
                                    song.use { it.commit().also { runCatching { offline.record(it, "pc") } } }
                                }
                                else -> { handles.remove(id)?.close(); null }
                            }
                        }
                    }
                    result.success(if (value == Unit) null else value)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: LibraryFailure) {
                    result.error(error.code, error.message, null)
                } catch (_: Exception) {
                    result.error("songFileUnavailable", "The Echo Link song file operation failed", null)
                }
            }
        }
    }

    private fun requireCapacity() {
        if (handles.size >= 8) throw LibraryFailure("songFilesBusy", "Too many active song files")
    }

    private fun record(file: Closeable): String = UUID.randomUUID().toString().also { handles[it] = file }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        scope.launch(NonCancellable + Dispatchers.IO) {
            lock.withLock {
                handles.values.forEach { runCatching { it.close() } }
                handles.clear()
            }
        }
    }
}
