package app.echo.android.ui.playback

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import app.echo.android.feature.player.LyricsManagerSheet
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.echo.android.EchoAndroidViewModel
import app.echo.android.data.EchoAppSettings
import app.echo.android.feature.player.NowPlayingScreen
import app.echo.android.feature.settings.SignalPathButton
import app.echo.android.model.library.ArtistSummary
import app.echo.android.model.lyrics.EchoLyricsLoadState
import app.echo.android.model.playback.EchoPlaybackStatus
import app.echo.android.model.playback.PlaybackPositionState
import app.echo.android.model.radio.EchoRadioStation
import kotlinx.coroutines.flow.StateFlow

@Composable
internal fun EchoNowPlayingHost(
    viewModel: EchoAndroidViewModel,
    playbackStatus: EchoPlaybackStatus,
    appSettings: EchoAppSettings,
    lyricsFontFamily: FontFamily?,
    onDismiss: () -> Unit,
    onOpenQueue: () -> Unit,
    onCast: (() -> Unit)? = null,
    castActive: Boolean = false,
    onPlayPause: () -> Unit = viewModel::playPause,
    onNext: () -> Unit = viewModel::skipNext,
    onPrevious: () -> Unit = viewModel::skipPrevious,
    onSeek: (Long) -> Unit = viewModel::seekTo,
    onImportLyrics: () -> Unit,
    onImportLyricsFont: () -> Unit,
    modifier: Modifier = Modifier,
    openLyricsRequestId: Int = 0,
    predictiveBackProgress: () -> Float = { 0f },
    presentationExpanded: Boolean = true,
    onDragProgress: (Float) -> Unit = {},
    onSuppressArtworkFlight: (Boolean) -> Unit = {},
    /** 投送到 DLNA / Chromecast 时换成远端进度。 */
    positionFlow: StateFlow<PlaybackPositionState> = viewModel.playbackPosition,
    onOpenAlbum: (app.echo.android.model.library.AlbumSummary) -> Unit,
    onOpenFolder: (app.echo.android.model.library.FolderSummary) -> Unit,
    onOpenArtist: (ArtistSummary) -> Unit = {},
    linkLyrics: EchoLyricsLoadState? = null,
    linkControls: (@Composable () -> Unit)? = null,
    onLinkToggleShuffle: (() -> Unit)? = null,
    onLinkCyclePlaybackMode: (() -> Unit)? = null,
    playbackNotice: String? = null,
    onOpenPlaybackSource: ((app.echo.android.model.playback.EchoAudioErrorKind) -> Unit)? = null,
) {
    // 传 State 引用而非值:进度 tick 不在宿主层触发重组,由页内叶子订阅
    EchoPlayerOrientationEffect(appSettings.playerOrientationLocked, presentationExpanded)
    val playbackPosition = positionFlow.collectAsStateWithLifecycle()
    val localPlayback = linkControls == null
    val signalPathAvailable = localPlayback && !castActive
    var showSignalPath by rememberSaveable { mutableStateOf(false) }
    val signalPathVisible = presentationExpanded && signalPathAvailable && showSignalPath
    if (signalPathVisible) {
        EchoSignalPathSheetHost(viewModel, playbackStatus, appSettings.dsp, onDismiss = { showSignalPath = false })
    }
    LaunchedEffect(presentationExpanded, signalPathAvailable) {
        if (!presentationExpanded || !signalPathAvailable) showSignalPath = false
    }
    val smartTransition = if (localPlayback) {
        app.echo.android.playback.EchoPlaybackProcessRuntime.smartTransitionVisual.collectAsStateWithLifecycle()
    } else null
    var artistPickerTrack by remember { mutableStateOf<app.echo.android.model.playback.EchoTrackRef?>(null) }
    artistPickerTrack?.let { track ->
        app.echo.android.feature.player.ContributingArtistsSheet(
            trackId = track.id,
            loadArtists = { viewModel.contributingArtists(track.id, track.artist, track.artworkUri) },
            onOpenArtist = { artist -> artistPickerTrack = null; onOpenArtist(artist) },
            onDismiss = { artistPickerTrack = null },
        )
    }
    var showEqualizer by rememberSaveable { mutableStateOf(false) }
    if (showEqualizer && presentationExpanded) {
        EchoEqualizerSheetHost(viewModel, appSettings, playbackStatus, onDismiss = { showEqualizer = false })
    }
    val lyricsState = linkLyrics ?: viewModel.lyricsState.collectAsStateWithLifecycle().value
    val isCurrentTrackFavorite = localPlayback &&
        viewModel.favoriteTrackIds.collectAsStateWithLifecycle().value.contains(playbackStatus.track?.id)
    var showLyricsManager by rememberSaveable(playbackStatus.track?.id) { mutableStateOf(false) }
    var lyricsSearchRequested by rememberSaveable(playbackStatus.track?.id) { mutableStateOf(false) }
    var showLyricsEditor by remember(playbackStatus.track?.id) { mutableStateOf(false) }
    if (showLyricsEditor) playbackStatus.track?.let { track ->
        val source = (lyricsState as? app.echo.android.model.lyrics.EchoLyricsLoadState.Ready)?.lyrics
            ?: app.echo.android.model.lyrics.EchoLyrics(lines = listOf(app.echo.android.model.lyrics.EchoLyricLine(-1, text = "")))
        app.echo.android.feature.player.LyricsEditorSheet(source,
            position = { if (castActive) playbackPosition.value.positionMs else viewModel.currentPlaybackPositionMs() },
            onPlayPause = onPlayPause, onSeek = onSeek,
            onSave = { viewModel.saveEditedLyrics(track.id, it) }, onDismiss = { showLyricsEditor = false },
            sourceLoading = lyricsState !is app.echo.android.model.lyrics.EchoLyricsLoadState.Ready &&
                lyricsState !is app.echo.android.model.lyrics.EchoLyricsLoadState.Missing,
            sourceError = (lyricsState as? app.echo.android.model.lyrics.EchoLyricsLoadState.Error)?.message)
    }
    var showTrackTools by remember(playbackStatus.track?.id) { mutableStateOf(false) }
    if (showTrackTools) playbackStatus.track?.let { track ->
        val loop by viewModel.abLoop.collectAsStateWithLifecycle()
        val tools = remember(viewModel) {
            val library = viewModel.libraryExperience
            app.echo.android.feature.player.TrackToolsActions(library::bookmarks, library::saveBookmark,
                library::deleteBookmark, viewModel::setAbLoop, library::clips, library::saveClip, library::renameClip, library::deleteClip, viewModel::playSavedClip)
        }
        val libraryTrack = remember(track) { app.echo.android.model.library.EchoTrack(track.id, track.uri, track.title, track.artist,
            album = track.album, artworkUri = track.artworkUri, durationMs = track.durationMs, sampleRateHz = track.sampleRateHz,
            clipStartMs = track.clipStartMs, clipEndMs = track.clipEndMs) }
        app.echo.android.feature.player.TrackToolsSheet(libraryTrack, {
            if (castActive) playbackPosition.value.positionMs else viewModel.currentPlaybackPositionMs()
        }, loop,
            (lyricsState as? app.echo.android.model.lyrics.EchoLyricsLoadState.Ready)?.lyrics, tools,
            onSeek = onSeek, onDismiss = { showTrackTools = false }, loopAvailable = !castActive)
    }
    if (showLyricsManager) key(playbackStatus.track?.id) {
        val candidates by viewModel.lyricsCandidates.collectAsStateWithLifecycle()
        val searching by viewModel.lyricsSearching.collectAsStateWithLifecycle()
        val error by viewModel.lyricsManagementError.collectAsStateWithLifecycle()
        DisposableEffect(Unit) { onDispose { viewModel.cancelLyricsSearch() } }
        LyricsManagerSheet(
            trackTitle = playbackStatus.track?.title.orEmpty(), candidates = candidates,
            searching = searching, error = error,
            searchRequested = lyricsSearchRequested,
            selectedId = (lyricsState as? app.echo.android.model.lyrics.EchoLyricsLoadState.Ready)?.lyrics?.metadata?.get("selection_id"),
            onSearch = viewModel::searchLyrics,
            onChoose = viewModel::selectLyricsCandidate,
            onChooseAwait = { id ->
                playbackStatus.track?.id?.let { viewModel.selectPlayerLyrics(id, it) } ?: false
            },
            onImport = { showLyricsManager = false; onImportLyrics() },
            encodingTools = {
                app.echo.android.feature.player.LyricsEncodingTools(viewModel::previewEncodedLyrics) { uri, charset ->
                    playbackStatus.track?.id?.let { viewModel.importEncodedLyrics(it, uri, charset) } ?: false
                }
            },
            onRemove = viewModel::removeLyricsSelection,
            onAdjustOffset = viewModel::adjustLyricsOffset,
            onDismiss = { showLyricsManager = false },
            onEdit = { showLyricsManager = false; showLyricsEditor = true },
        )
    }
    val songRemoval = if (localPlayback) rememberPlayerSongRemoval(viewModel) else null
    val songActions = if (songRemoval != null && presentationExpanded) key(playbackStatus.track?.id) {
        rememberNowPlayingSongActions(
            viewModel, playbackStatus.track, onOpenAlbum, onOpenFolder, onOpenEqualizer = { showEqualizer = true },
            onSearchLyrics = { lyricsSearchRequested = true; showLyricsManager = true; viewModel.searchLyrics() },
            removal = songRemoval,
            diagnostics = playbackStatus.diagnostics,
        )
    } else app.echo.android.feature.player.NowPlayingSongActions()
    LaunchedEffect(presentationExpanded) {
        if (!presentationExpanded) {
            showEqualizer = false
            showLyricsManager = false
            showLyricsEditor = false
            showTrackTools = false
        }
    }
    NowPlayingScreen(
        songActions = songActions,
        playerMenuLayout = appSettings.playerMenuLayout,
        onSavePlayerMenuLayout = viewModel::savePlayerMenuLayout,
        status = playbackStatus,
        positionState = playbackPosition,
        smartTransitionState = smartTransition,
        lyricsState = lyricsState,
        bluetoothLyricsDelayMs = if (castActive || !localPlayback) 0 else appSettings.lyricsOptions.bluetoothDelayMs,
        translationCurrentOnly = appSettings.lyricsOptions.translationCurrentOnly,
        onTranslationCurrentOnlyChange = { viewModel.setLyricsOptions(appSettings.lyricsOptions.copy(translationCurrentOnly = it)) },
        lyricsTranslationScale = appSettings.lyricsOptions.translationScale,
        lyricsRomanizationScale = appSettings.lyricsOptions.romanizationScale,
        onLyricsTranslationScaleChange = { viewModel.setLyricsOptions(appSettings.lyricsOptions.copy(translationScale = it)) },
        onLyricsRomanizationScaleChange = { viewModel.setLyricsOptions(appSettings.lyricsOptions.copy(romanizationScale = it)) },
        showLyricsControlDeck = localPlayback && appSettings.showLyricsControlDeck,
        playerPageStyle = appSettings.playerPageStyle,
        playerTextScale = appSettings.playerTextScale,
        playerArtworkScale = appSettings.playerArtworkScale,
        onPlayerAppearanceChange = viewModel::setPlayerAppearance,
        appearancePacks = { app.echo.android.appearance.EchoAppearancePacks(it) },
        lyricsFontFamily = lyricsFontFamily,
        lyricsPageStyle = appSettings.lyricsPageStyle,
        lyricsBackdrop = appSettings.lyricsBackdrop,
        lyricsFontMode = appSettings.lyricsFontFamily,
        lyricsFontScale = appSettings.lyricsFontScale,
        lyricsColorMode = appSettings.lyricsColorMode,
        lyricsAlignment = appSettings.lyricsAlignment,
        lyricsLineSpacing = appSettings.lyricsLineSpacing,
        lyricsBackgroundDim = appSettings.lyricsBackgroundDim,
        lyricsWordHighlightEnabled = appSettings.lyricsWordHighlightEnabled,
        lyricsEstimatedWordHighlightEnabled = appSettings.lyricsEstimatedWordHighlightEnabled,
        lyricsWordHighlightIntensity = appSettings.lyricsWordHighlightIntensity,
        lyricsWordHighlightStyle = appSettings.lyricsWordHighlightStyle,
        lyricsImmersiveModeEnabled = appSettings.lyricsImmersiveModeEnabled,
        lyricsShowTranslation = appSettings.lyricsShowTranslation,
        lyricsShowRomanization = appSettings.lyricsShowRomanization,
        lyricsFocusGlowEnabled = appSettings.lyricsFocusGlowEnabled,
        importedFontUri = appSettings.importedFontUri,
        onlineLyricsEnabled = appSettings.onlineLyricsEnabled,
        onDismiss = onDismiss,
        onPlayPause = onPlayPause,
        onRetryPlayback = if (localPlayback && !castActive) viewModel::retryPlayback else null,
        onOpenPlaybackSource = onOpenPlaybackSource.takeIf { localPlayback && !castActive },
        onNext = onNext,
        onPrevious = onPrevious,
        onSeek = onSeek,
        onOpenQueue = onOpenQueue,
        onOpenTrackTools = { showTrackTools = true },
        onCast = onCast,
        castActive = castActive,
        onSetRepeatMode = viewModel::setRepeatMode,
        onSetPlaybackMode = if (localPlayback) viewModel::setPlaybackMode else null,
        onCycleExternalPlaybackMode = onLinkCyclePlaybackMode,
        onToggleShuffle = if (localPlayback) viewModel::toggleShuffle else onLinkToggleShuffle,
        onSetPlaybackSpeed = viewModel::setPlaybackSpeed,
        onSetSleepTimer = viewModel::setSleepTimer,
        onSetSleepTimerEndOfTrack = viewModel::setSleepTimerEndOfTrack,
        onCancelSleepTimer = viewModel::cancelSleepTimer,
        onSetReplayGain = viewModel::setReplayGain,
        onSetReplayGainMode = viewModel::setReplayGainMode,
        onAdjustReplayGainPreamp = viewModel::adjustReplayGainPreamp,
        replayGainScanState = viewModel.replayGainScanState.collectAsStateWithLifecycle().value,
        onScanReplayGain = viewModel::scanReplayGainForCurrentTrack,
        onImportLyrics = if (localPlayback) ({ lyricsSearchRequested = false; showLyricsManager = true }) else null,
        onAdjustLyricsOffset = if (localPlayback) viewModel::adjustLyricsOffset else null,
        onResetLyricsOffset = viewModel::resetLyricsOffset,
        onImportLyricsFont = onImportLyricsFont,
        onLyricsPageStyleChange = viewModel::setLyricsPageStyle,
        onLyricsBackdropChange = viewModel::setLyricsBackdrop,
        onLyricsFontFamilyChange = viewModel::setLyricsFontFamily,
        onLyricsFontScaleChange = viewModel::setLyricsFontScale,
        onLyricsColorModeChange = viewModel::setLyricsColorMode,
        onLyricsAlignmentChange = viewModel::setLyricsAlignment,
        onLyricsLineSpacingChange = viewModel::setLyricsLineSpacing,
        onLyricsBackgroundDimChange = viewModel::setLyricsBackgroundDim,
        onLyricsWordHighlightEnabledChange = viewModel::setLyricsWordHighlightEnabled,
        onLyricsEstimatedWordHighlightEnabledChange = viewModel::setLyricsEstimatedWordHighlightEnabled,
        onLyricsWordHighlightIntensityChange = viewModel::setLyricsWordHighlightIntensity,
        onLyricsImmersiveModeChange = viewModel::setLyricsImmersiveModeEnabled,
        onLyricsWordHighlightStyleChange = viewModel::setLyricsWordHighlightStyle,
        onLyricsShowTranslationChange = viewModel::setLyricsShowTranslation,
        onLyricsShowRomanizationChange = viewModel::setLyricsShowRomanization,
        onLyricsFocusGlowChange = viewModel::setLyricsFocusGlowEnabled,
        onShowLyricsControlDeckChange = viewModel::setShowLyricsControlDeck,
        onOnlineLyricsEnabledChange = viewModel::setOnlineLyricsEnabled,
        isCurrentTrackFavorite = isCurrentTrackFavorite,
        onToggleFavorite = { viewModel.toggleFavorite() },
        onOpenArtist = if (localPlayback) ({ trackId, artistName ->
            if (!EchoRadioStation.isRadio(trackId)) {
                artistPickerTrack = playbackStatus.track?.takeIf { it.id == trackId }?.copy(artist = artistName)
            }
        }) else null,
        externalPlaybackControls = linkControls,
        signalPathControl = if (signalPathAvailable) {
            { tint -> SignalPathButton(playbackStatus, tint) { showSignalPath = true } }
        } else null,
        signalPathVisible = signalPathVisible,
        playbackNotice = playbackNotice,
        openLyricsRequestId = openLyricsRequestId,
        predictiveBackProgress = predictiveBackProgress,
        presentationExpanded = presentationExpanded,
        onDragProgress = onDragProgress,
        onSuppressArtworkFlight = onSuppressArtworkFlight,
        modifier = modifier.fillMaxSize(),
    )
}
