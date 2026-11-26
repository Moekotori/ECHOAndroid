package app.echo.android.connect

import app.echo.android.model.connect.EchoRemoteCommand
import app.echo.android.model.connect.EchoRemoteEndpoint
import app.echo.android.model.connect.EchoRemotePlaybackQueue
import app.echo.android.model.connect.EchoRemoteQueueState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Demand-driven browsing: no timers, and one request or queue mutation at a time. */
internal class EchoLinkRemoteQueue(
    private val scope: CoroutineScope,
    private val transport: EchoLinkTransport,
    private val endpoint: () -> EchoRemoteEndpoint?,
    private val fallback: () -> EchoRemotePlaybackQueue,
    private val errorMessage: (Throwable) -> String,
) {
    private val mutableState = MutableStateFlow(EchoRemoteQueueState())
    val state = mutableState.asStateFlow()
    fun confirmSelection(queueId: String) { mutableState.value = state.value.copy(currentQueueId = queueId) }
    private var job: Job? = null
    private var generation = 0L
    private var watching = false
    private var visibleAnchor = 0
    private var pendingIdentity: Pair<Long, String?>? = null
    private var lastRequestedRevision: Long? = null
    private var lastLoadedPage = 0

    fun startWatching() { watching = true }
    fun stopWatching() { watching = false; visibleAnchor = 0; cancel(clear = true) }
    fun setVisibleAnchor(index: Int) { visibleAnchor = index.coerceAtLeast(0) }
    fun observe(revision: Long?, currentQueueId: String?) {
        if (!watching || state.value.unsupported || revision == null) return
        if (revision != 0L && (revision < (state.value.revision ?: 0L) || revision < (pendingIdentity?.first ?: 0L))) return
        if (job?.isActive == true || state.value.isMoving) {
            pendingIdentity = revision to currentQueueId
            return
        }
        if (revision != state.value.revision) {
            if (revision == lastRequestedRevision && state.value.error != null) return
            lastRequestedRevision = revision
            reloadWindow()
        } else if (currentQueueId != state.value.currentQueueId) {
            mutableState.value = state.value.copy(currentQueueId = currentQueueId)
        }
    }
    private fun finishRequest(request: Long) {
        if (request != generation) return
        job = null
        val pending = pendingIdentity
        pendingIdentity = null
        pending?.let { observe(it.first, it.second) }
    }
    private fun reloadWindow(keepError: String? = null) {
        cancel()
        load(visibleAnchor / state.value.pageSize + 1, replaceWindow = true, requestError = keepError)
    }

    fun cancel(clear: Boolean = false) {
        generation++
        pendingIdentity = null
        if (clear) { lastRequestedRevision = null; lastLoadedPage = 0 }
        job?.cancel(); job = null
        mutableState.value = if (clear) EchoRemoteQueueState() else mutableState.value.copy(
            isLoading = false, isLoadingMore = false, isMoving = false)
    }
    fun refresh(keepError: String? = null) { cancel(); load(1, requestError = keepError) }
    fun refreshAfterMutation() { if (watching) reloadWindow() }
    fun resetForServerRestart() {
        cancel(clear = true)
        if (watching) load(1)
    }
    fun loadMore() {
        val current = state.value
        if (job?.isActive == true || current.unsupported || lastLoadedPage.toLong() * current.pageSize >= current.totalCount) return
        load(lastLoadedPage + 1)
    }
    fun loadPrevious() {
        val current = state.value
        if (job?.isActive == true || current.unsupported || current.offset == 0) return
        load(current.offset / current.pageSize, prepend = true)
    }
    private fun load(page: Int, prepend: Boolean = false, requestError: String? = null, replaceWindow: Boolean = false) {
        val target = endpoint() ?: return
        val request = ++generation
        mutableState.value = state.value.copy(isLoading = replaceWindow || (page == 1 && !prepend),
            isLoadingMore = !replaceWindow && (page > 1 || prepend), error = requestError)
        job = scope.launch {
            try {
                val result = transport.fetchPlaybackQueue(target, page)
                if (request != generation || !EchoLinkRequestPolicy.isSameEndpoint(endpoint(), target)) return@launch
                val current = state.value
                if (result.totalCount == 0 && result.items.isEmpty()) {
                    lastLoadedPage = 0
                    mutableState.value = result.copy(offset = 0, error = requestError)
                    return@launch
                }
                if (!replaceWindow && (page > 1 || prepend) &&
                    (result.revision != current.revision || result.pageSize != current.pageSize)) {
                    reloadWindow(errorMessage(EchoLinkHttpException("playback_queue_session_conflict"))); return@launch
                }
                if (replaceWindow && result.items.isEmpty() && result.totalCount > 0 && page > 1) {
                    val lastPage = (result.totalCount - 1) / result.pageSize + 1
                    // Only a genuinely out-of-range anchor can be repaired by moving back.
                    // An empty page inside the declared range must stop with a retryable error.
                    if (page > lastPage) {
                        visibleAnchor = result.totalCount - 1
                        load(lastPage, replaceWindow = true, requestError = requestError)
                        return@launch
                    }
                }
                if (result.items.isEmpty() && result.totalCount > 0) {
                    throw EchoLinkHttpException("PC returned an incomplete queue page")
                }
                val extending = !replaceWindow && (page > 1 || prepend)
                val combined = if (!extending) result.items else if (prepend) result.items + current.items else current.items + result.items
                // Keep whole pages so the next request stays aligned for 24/50-row PCs too.
                val windowLimit = (1000 / result.pageSize) * result.pageSize
                val dropped = (combined.size - windowLimit).coerceAtLeast(0)
                val keptItems = if (prepend) combined.take(windowLimit) else combined.drop(dropped)
                lastLoadedPage = if (!extending || !prepend) page else
                    (keptItems.lastOrNull()?.queueIndex ?: (lastLoadedPage * result.pageSize - 1)) / result.pageSize + 1
                mutableState.value = result.copy(
                    items = keptItems,
                    offset = if (replaceWindow || prepend) (page - 1) * result.pageSize else if (extending)
                        keptItems.firstOrNull()?.queueIndex ?: (current.offset + dropped) else 0,
                    error = requestError,
                )
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) {
                if (request != generation) return@launch
                val oldPc = (error as? EchoLinkHttpException)?.statusCode == 404
                val preview = fallback()
                mutableState.value = if (oldPc) EchoRemoteQueueState(items = preview.items,
                    totalCount = preview.totalCount, unsupported = true, error = errorMessage(EchoLinkHttpException("unknown_command")))
                else state.value.copy(isLoading = false, isLoadingMore = false, error = errorMessage(error))
            } finally { finishRequest(request) }
        }
    }
    fun move(queueId: String, toIndex: Int) {
        if (state.value.isMoving) return
        cancel()
        val target = endpoint() ?: return
        val current = state.value
        val revision = current.revision ?: return
        if (current.unsupported || !current.supportsEditing || toIndex !in 0 until current.totalCount) return
        val request = ++generation
        mutableState.value = current.copy(isMoving = true, error = null)
        job = scope.launch {
            try {
                val response = transport.sendCommand(target, EchoRemoteCommand.QueueMove(queueId, toIndex, revision))
                if (request != generation || !EchoLinkRequestPolicy.isSameEndpoint(endpoint(), target)) return@launch
                if (target.supportsCompanionPlaybackControls) {
                    reloadWindow()
                    return@launch
                }
                val playback = response?.playback
                val nextRevision = playback?.queue?.revision
                val from = current.items.indexOfFirst { it.queueId == queueId }
                val relativeTarget = toIndex - current.offset
                if (nextRevision == null || from < 0 || relativeTarget !in current.items.indices) {
                    refresh()
                } else {
                    val reordered = current.items.toMutableList()
                    reordered.add(relativeTarget, reordered.removeAt(from))
                    mutableState.value = current.copy(items = reordered.mapIndexed { index, item -> item.copy(queueIndex = index + current.offset) },
                        revision = nextRevision, isMoving = false, error = null,
                        currentQueueId = if (playback?.queueIdentityAvailable == true) playback.queue.currentQueueId else current.currentQueueId)
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) {
                if (request == generation) {
                    mutableState.value = state.value.copy(isMoving = false, error = errorMessage(error))
                    if ((error as? EchoLinkHttpException)?.statusCode == 409) reloadWindow(errorMessage(error))
                }
            } finally { finishRequest(request) }
        }
    }
}
