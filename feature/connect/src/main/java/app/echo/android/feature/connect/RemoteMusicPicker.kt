package app.echo.android.feature.connect

import app.echo.android.design.EchoModalSheet
import app.echo.android.design.EchoIcon

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.snapshotFlow
import app.echo.android.model.connect.EchoLinkLibraryQueryPolicy
import kotlinx.coroutines.flow.distinctUntilChanged
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import app.echo.android.model.connect.EchoRemoteLibraryState
import app.echo.android.model.connect.EchoRemoteTrack
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun RemoteMusicPicker(
    initialQueue: Boolean,
    library: EchoRemoteLibraryState,
    queueItems: List<EchoRemoteTrack>,
    currentTrackId: String?,
    pcTitle: String,
    remoteError: String?,
    onSearchLibrary: (String) -> Unit,
    onLoadMoreLibrary: () -> Unit = {},
    onPlayTrack: (String) -> Unit,
    onOpenFullQueue: (() -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    var showQueue by rememberSaveable { mutableStateOf(initialQueue) }
    var query by rememberSaveable { mutableStateOf("") }
    val search = query.trim()
    val searchLibrary by rememberUpdatedState(onSearchLibrary)
    var requestedQuery by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(search, showQueue) {
        if (!showQueue) {
            if (search.isNotEmpty()) delay(300)
            requestedQuery = search
            searchLibrary(search)
        }
    }
    val source = if (showQueue) queueItems else library.tracks
    val needsFilter = search.isNotEmpty() && (showQueue || library.trackResultQuery != search)
    val awaitingQuery = !showQueue && (
        requestedQuery != search || library.query.trim() != search || (needsFilter && library.isLoading)
        )
    // Keep server matches as-is. Only queue searches and local fallbacks need to scan rows.
    var matchingIndices by remember(source, search, needsFilter, awaitingQuery) { mutableStateOf<List<Int>?>(null) }
    LaunchedEffect(source, search, needsFilter, awaitingQuery) {
        if (!needsFilter || awaitingQuery) return@LaunchedEffect
        matchingIndices = withContext(Dispatchers.Default) {
            buildList {
                source.forEachIndexed { index, track ->
                    ensureActive()
                    if (track.title.contains(search, true) ||
                        track.artist.contains(search, true) || track.album.orEmpty().contains(search, true)) {
                        add(index)
                    }
                }
            }
        }
    }
    val filtered = matchingIndices
    val loading = (needsFilter && filtered == null) || (!showQueue && (awaitingQuery || library.isLoading || library.isLoadingMore))
    val visibleCount = when {
        awaitingQuery -> 0
        needsFilter -> filtered?.size ?: 0
        else -> source.size
    }
    val listState = rememberLazyListState()
    val loadMore = rememberUpdatedState(onLoadMoreLibrary)
    val pageableCount = if (showQueue || needsFilter) visibleCount else library.totalCount
    LaunchedEffect(listState, visibleCount, pageableCount, library.isLoadingMore, showQueue) {
        if (showQueue || library.isLoadingMore || visibleCount == 0 || pageableCount <= visibleCount) return@LaunchedEffect
        snapshotFlow {
            val visible = listState.layoutInfo.visibleItemsInfo
            EchoLinkLibraryQueryPolicy.shouldRequestNextPage(
                loadedCount = visibleCount,
                totalCount = pageableCount,
                lastVisibleIndex = visible.lastOrNull()?.index ?: -1,
                visibleItemCount = visible.size,
                firstVisibleIndex = visible.firstOrNull()?.index ?: 0,
            )
        }.distinctUntilChanged().collect { request ->
            if (request) loadMore.value()
        }
    }
    LaunchedEffect(showQueue, search) { listState.scrollToItem(0) }
    EchoModalSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.88f).imePadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 24.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(stringResource(if (showQueue) R.string.feature_connect_pc_queue_2e91c4 else R.string.remote_choose_music),
                        style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                    Text(stringResource(R.string.remote_picker_destination, pcTitle),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                IconButton(onDismiss) { EchoIcon(Icons.Rounded.Close, stringResource(R.string.remote_close)) }
            }
            CompositionLocalProvider(LocalRippleConfiguration provides null) {
                SecondaryTabRow(selectedTabIndex = if (showQueue) 1 else 0) {
                    Tab(selected = !showQueue, onClick = { showQueue = false }, text = { Text(stringResource(R.string.remote_pc_library)) })
                    Tab(selected = showQueue, onClick = {
                        if (onOpenFullQueue == null) showQueue = true
                        else {
                            onDismiss()
                            onOpenFullQueue()
                        }
                    }, text = { Text(stringResource(R.string.feature_connect_pc_queue_2e91c4)) })
                }
            }
            OutlinedTextField(
                value = query, onValueChange = { query = it }, singleLine = true,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 12.dp),
                label = { Text(stringResource(R.string.remote_search)) },
                leadingIcon = { EchoIcon(Icons.Rounded.Search, null) },
                trailingIcon = if (query.isNotEmpty()) {
                    { IconButton({ query = "" }) { EchoIcon(Icons.Rounded.Close, stringResource(R.string.remote_clear_search)) } }
                } else null,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            )
            if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
            val error = remoteError ?: if (!showQueue && !awaitingQuery) library.error else null
            if (!error.isNullOrBlank()) {
                Column(Modifier.padding(horizontal = 24.dp, vertical = 8.dp)) {
                    Text(error, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    if (!showQueue) TextButton({ searchLibrary(search) }) {
                        Text(stringResource(R.string.feature_connect_refresh_828c69))
                    }
                }
            }
            if (visibleCount == 0) {
                Box(Modifier.weight(1f).fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(when {
                        loading -> R.string.remote_loading
                        search.isNotEmpty() -> R.string.remote_no_results
                        showQueue -> R.string.remote_empty_queue
                        else -> R.string.remote_empty_library
                    }), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else {
                LazyColumn(state = listState, modifier = Modifier.weight(1f).fillMaxWidth(),
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
                    verticalArrangement = Arrangement.spacedBy(0.dp)) {
                    // Queue entries may repeat the same track; preserve their original positions.
                    items(visibleCount, key = { position ->
                        val index = filtered?.get(position) ?: position
                        "${source[index].id.orEmpty()}:$index"
                    }, contentType = { "pcTrack" }) { position ->
                        val track = source[filtered?.get(position) ?: position]
                        Column {
                            RemoteMusicRow(
                                track = track,
                                current = !track.id.isNullOrBlank() && track.id == currentTrackId,
                                onClick = {
                                    track.id?.takeIf(String::isNotBlank)?.let {
                                        onPlayTrack(it)
                                        onDismiss()
                                    }
                                },
                            )
                            HorizontalDivider(Modifier.padding(start = 72.dp),
                                color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
                        }
                    }
                }
            }
        }
    }
}
