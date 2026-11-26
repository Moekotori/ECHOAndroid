package app.echo.android.data

import app.echo.android.model.library.LibraryScanOptions
import app.echo.android.model.library.LibraryFolderScanRules
import app.echo.android.model.settings.EchoBackgroundStyle
import app.echo.android.model.settings.EchoLibraryLayout
import app.echo.android.model.settings.EchoHomeLayout

import app.echo.android.i18n.echoAppLanguage
import android.content.Context
import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.floatPreferencesKey
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import app.echo.android.model.playback.EchoChannelBalance
import app.echo.android.model.playback.EchoChannelBalanceMonoMode
import app.echo.android.model.playback.EchoChannelBalanceState
import app.echo.android.model.playback.EchoEqualizerPreset
import app.echo.android.model.playback.EchoEqualizerPresets
import app.echo.android.model.playback.EchoEqualizerUserPreset
import app.echo.android.model.playback.EchoEqualizerUserPresets
import app.echo.android.model.playback.EchoOutputDspPolicy
import app.echo.android.model.playback.OpraEqBand
import app.echo.android.model.playback.EchoShuffleMode
import app.echo.android.model.playback.EchoShuffleOptions
import app.echo.android.model.playback.EchoRepeatMode
import app.echo.android.model.playback.EchoReplayGainMode
import app.echo.android.model.playback.EchoTrackRef
import app.echo.android.model.settings.EchoAppLanguage
import app.echo.android.model.settings.EchoBackgroundMode
import app.echo.android.model.settings.EchoFontFamilyMode
import app.echo.android.model.settings.EchoLyricsMotionMode
import app.echo.android.model.settings.EchoThemeMode
import app.echo.android.model.settings.EchoLyricsBackdrop
import app.echo.android.model.settings.EchoLyricsPageStyle
import app.echo.android.model.settings.EchoLyricsWordHighlightStyle
import app.echo.android.model.settings.EchoPlayerPageStyle
import app.echo.android.model.settings.EchoColorTheme
import app.echo.android.model.settings.EchoCustomColors
import app.echo.android.model.settings.EchoSavedColorTheme
import app.echo.android.model.settings.EchoSavedColorThemeResult
import app.echo.android.model.settings.EchoSavedColorThemes
import app.echo.android.model.settings.toEchoOpaqueColor
import app.echo.android.model.settings.EchoPerformanceMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import org.json.JSONArray
import org.json.JSONObject
import java.nio.charset.StandardCharsets
import java.security.MessageDigest

internal val Context.echoSettings by preferencesDataStore(name = "echo-settings")
private val Context.echoPlaybackResumeSettings by preferencesDataStore(name = "echo-playback-resume")
private val PlaybackResumeKey = stringPreferencesKey("playback_resume")
data class EchoAppSettings(
    val libraryScanOptions: LibraryScanOptions = LibraryScanOptions(),
    val trackTransitions: app.echo.android.model.playback.EchoTrackTransitionOptions = app.echo.android.model.playback.EchoTrackTransitionOptions(),
    val shuffleOptions: EchoShuffleOptions = EchoShuffleOptions(),
    val preferOffload: Boolean = true,
    val lastOutputRoute: String = "system",
    val dynamicArtworkEnabled: Boolean = true,
    val compactModeEnabled: Boolean = false,
    val dynamicColorEnabled: Boolean = false,
    val playbackHapticsEnabled: Boolean = true,
    val performanceMode: String = EchoPerformanceMode.Auto.id,
    val trackAudioInfoTagsVisible: Boolean = true,
    val pcHandoffEnabled: Boolean = true,
    val showLyricsControlDeck: Boolean = false,
    val playerPageStyle: String = "classic",
    val playerTextScale: Float = 1f,
    val playerArtworkScale: Float = 1f,
    val onlineLyricsEnabled: Boolean = false,
    val lockScreenLyricsEnabled: Boolean = true,
    val lyricsOptions: app.echo.android.model.settings.EchoLyricsOptions = app.echo.android.model.settings.EchoLyricsOptions(),
    val playerOrientationLocked: Boolean = false,
    val pauseOnMute: Boolean = false,
    val floatingLyrics: app.echo.android.model.settings.EchoFloatingLyricsSettings =
        app.echo.android.model.settings.EchoFloatingLyricsSettings(),
    val usbExclusiveEnabled: Boolean = false,
    val usbBitPerfectEnabled: Boolean = false,
    val usbOutputOptions: app.echo.android.model.playback.EchoUsbOutputOptions = app.echo.android.model.playback.EchoUsbOutputOptions(),
    val usbExclusiveAutoRequestOnStartup: Boolean = true,
    val audioFocusEnabled: Boolean = true,
    val audioInterruptionPolicy: String = "duck",
    val sleepTimerFinishTrack: Boolean = true,
    val stopOnTaskRemoved: Boolean = false,
    val pauseOnAudioDisconnect: Boolean = true,
    val resumeOnAudioReconnect: Boolean = false,
    val dsp: app.echo.android.model.playback.EchoDspSettings = app.echo.android.model.playback.EchoDspSettings(),
    val volume: app.echo.android.model.playback.EchoVolumeSettings = app.echo.android.model.playback.EchoVolumeSettings(),
    val equalizerEnabled: Boolean = false,
    val mseb: app.echo.android.model.playback.EchoMsebState = app.echo.android.model.playback.EchoMsebState(),
    val msebUserPresets: List<app.echo.android.model.playback.EchoMsebUserPreset> = emptyList(),
    val equalizerPreset: String = EchoEqualizerPreset.Flat,
    val equalizerBandGains: List<Float> = EchoEqualizerPresets.gainsForPreset(EchoEqualizerPreset.Flat),
    val equalizerPreampDb: Float = 0f,
    val equalizerOptions: app.echo.android.model.playback.EchoEqOptions = app.echo.android.model.playback.EchoEqOptions(),
    val headphoneCorrection: app.echo.android.model.playback.EchoHeadphoneCorrectionSettings = app.echo.android.model.playback.EchoHeadphoneCorrectionSettings(),
    val equalizerParametric: Boolean = false,
    val equalizerSourceLabel: String? = null,
    val equalizerFilters: List<OpraEqBand> = emptyList(),
    val equalizerUserPresets: List<EchoEqualizerUserPreset> = emptyList(),
    val equalizerActiveUserPresetId: String? = null,
    val equalizerDevicePresetIds: Map<String, String> = emptyMap(),
    val outputAudioProfileKeys: Set<String> = emptySet(),
    val opraLastQuery: String = "",
    val channelBalance: EchoChannelBalanceState = EchoChannelBalanceState(),
    val customBackgroundMode: String = EchoBackgroundMode.Default,
    val customBackgroundUri: String? = null,
    val startupBackgroundUri: String? = null,
    val customBackgroundBlur: Float = 24f,
    val customBackgroundBrightness: Float = 0.88f,
    val customBackgroundGlass: Float = 0.42f,
    val customBackgroundScale: Float = 1.05f,
    val customBackgroundPositionX: Float = 0f,
    val customBackgroundPositionY: Float = 0f,
    val uiFontFamily: String = EchoFontFamilyMode.System,
    val uiFontScale: Float = 1f,
    val uiDensityScale: Float = 1f,
    val lyricsPageStyle: String = EchoLyricsPageStyle.Mist.id,
    val lyricsBackdrop: String = EchoLyricsBackdrop.Fluid.id,
    val lyricsFontFamily: String = EchoLyricsPageStyle.Mist.defaultFontFamily,
    val lyricsFontScale: Float = 1f,
    val lyricsColorMode: String = EchoLyricsColorMode.White,
    val lyricsAlignment: String = EchoLyricsPageStyle.Mist.defaultAlignment,
    val lyricsLineSpacing: Float = 1f,
    val lyricsBackgroundDim: Float = 0f,
    val lyricsWordHighlightEnabled: Boolean = true,
    val lyricsEstimatedWordHighlightEnabled: Boolean = false,
    val lyricsWordHighlightIntensity: Float = 1f,
    val lyricsWordHighlightStyle: String = EchoLyricsWordHighlightStyle.Sweep.id,
    val lyricsImmersiveModeEnabled: Boolean = false,
    val lyricsMotionMode: String = EchoLyricsMotionMode.Smooth,
    val lyricsShowTranslation: Boolean = true,
    val lyricsShowRomanization: Boolean = true,
    val lyricsFocusGlowEnabled: Boolean = false,
    val importedFontUri: String? = null,
    val themeMode: String = EchoThemeMode.Light,
    val colorTheme: String = EchoColorTheme.Default.id,
    val customColors: EchoCustomColors = EchoCustomColors.Default,
    val savedColorThemes: List<EchoSavedColorTheme> = emptyList(),
    val appliedSavedColorThemeId: String? = null,
    val appLanguage: String = EchoAppLanguage.System,
    val scheduledDarkModeEnabled: Boolean = false,
    val scheduledDarkStartMinute: Int = 22 * 60,
    val scheduledDarkEndMinute: Int = 7 * 60,
    val lastFmOptions: app.echo.android.model.settings.LastFmOptions = app.echo.android.model.settings.LastFmOptions(),
    val lastFmEnabled: Boolean = false,
    val lastFmApiKey: String? = null,
    val lastFmSharedSecret: String? = null,
    val lastFmUsername: String? = null,
    val lastFmSessionKey: String? = null,
    val setlistFmApiKey: String? = null,
    val echoLinkPcAddress: String? = null,
    val echoLinkPcToken: String? = null,
    val echoLinkV2Events: Boolean = false,
    val echoLinkAutoReconnectEnabled: Boolean = true,
    val echoLinkPreferLinkedLibrary: Boolean = true,
    val echoLinkSharePhoneLibraryEnabled: Boolean = true,
    val echoLinkPhonePresenceEnabled: Boolean = false,
    val echoLinkPhoneLibraryPort: Int = app.echo.android.model.connect.EchoLinkSharingPort.DefaultPhone,
    val echoLinkSavedPcs: List<app.echo.android.model.connect.EchoSavedPcEndpoint> = emptyList(),
    val replayGainMode: String = EchoReplayGainMode.Auto.id,
    val replayGainEnabled: Boolean = false,
    val replayGainPreampDb: Float = 0f,
    val librarySelectedSource: String = EchoLibrarySelectedSource.Local,
    val watchedFolderRescanEnabled: Boolean = LibraryFolderWatchPolicy.RescanEnabledByDefault,
    val subsonicServerUrl: String? = null,
    val subsonicUsername: String? = null,
    val subsonicPassword: String? = null,
    val subsonicConnections: List<SubsonicEndpoint> = emptyList(),
    val webDavServerUrl: String? = null,
    val webDavUsername: String? = null,
    val webDavPassword: String? = null,
    val smbServerUrl: String? = null,
    val smbUsername: String? = null,
    val smbPassword: String? = null,
    val jellyfinServerUrl: String? = null,
    val jellyfinUsername: String? = null,
    val jellyfinPassword: String? = null,
    val jellyfinAccessToken: String? = null,
    val jellyfinUserId: String? = null,
    val listenBrainzEnabled: Boolean = false,
    val listenBrainzToken: String? = null,
    val homeLayout: EchoHomeLayout = EchoHomeLayout(),
    val libraryLayout: EchoLibraryLayout = EchoLibraryLayout(),
    val playerMenuLayout: app.echo.android.model.settings.EchoPlayerMenuLayout = app.echo.android.model.settings.EchoPlayerMenuLayout(),
)

object EchoLyricsColorMode {
    const val White = "white"
    const val Warm = "warm"
    const val Blue = "blue"
    const val Violet = "violet"
    const val Mint = "mint"
}

object EchoLyricsAlignment {
    const val Vertical = "vertical"
    const val Start = "start"
    const val Center = "center"
    const val Dynamic = "dynamic"
}

object EchoLibrarySelectedSource {
    const val Local = "local"
    const val PcEcho = "pc_echo"
    const val Cloud = "cloud"
}

data class EchoSavedPlaybackSession(
    val queue: List<EchoTrackRef>,
    val currentIndex: Int,
    val positionMs: Long,
    val playWhenReady: Boolean,
    val shuffleEnabled: Boolean = false,
    val repeatMode: EchoRepeatMode = EchoRepeatMode.Off,
    val playbackSpeed: Float = 1f,
    val playbackPitch: Float = 1f,
    val shuffleOrder: List<Int> = emptyList(),
    val shuffleResume: app.echo.android.model.playback.PlaybackShuffleResume? = null,
)

class EchoSettingsStore(
    private val context: Context,
    private val secrets: EchoSecretStore = EchoSecretStore(context),
) {
    @Volatile
    private var cachedStartupThemeSnapshot: EchoStartupThemeSnapshot? = null
    @Volatile
    private var cachedPlaybackQueueIdentity: String? = null
    @Volatile
    private var playbackQueueIdentityLoaded: Boolean = false

    fun startupAppSettingsSnapshot(): EchoAppSettings =
        context.readEchoStartupThemeSnapshot().toAppSettings().let { snapshot ->
            snapshot.copy(appLanguage = context.echoAppLanguage(snapshot.appLanguage))
        }

    fun cacheStartupThemeSnapshot(
        settings: EchoAppSettings,
        synchronous: Boolean = false,
    ) {
        cacheStartupThemeSnapshot(settings.toStartupThemeSnapshot(), synchronous)
    }

    val volumeSnapshot: Flow<EchoVolumeSnapshot> = context.echoSettings.data
        .map(EchoVolumePreferences::snapshot).distinctUntilChanged()

    suspend fun readLaunchPerformanceMode(): EchoPerformanceMode =
        EchoPerformanceMode.fromId(context.echoSettings.data.first()[Keys.PerformanceMode])

    val appSettings: Flow<EchoAppSettings> =
        context.echoSettings.data.mapSettingsSnapshot(
            revision = { preferences ->
                secrets.revision to context.echoAppLanguage(EchoAppLanguage.fromId(preferences[Keys.AppLanguage]))
            },
        ) { preferences ->
            val savedColorThemes = EchoSavedColorThemeCodec.decode(preferences[Keys.SavedColorThemes])
            val subsonicConnections = decodeSubsonicConnections(secrets.get(EchoSecretKeys.SubsonicConnections))
            val themeMode = normalizeThemeMode(preferences[Keys.ThemeMode])
            val lyricsStyle = PlayerAppearancePreferences.lyricsStyle(preferences)
            val legacyEq = LegacyGraphicEq.filters(preferences[Keys.EqualizerPreset], preferences[Keys.EqualizerBandGains], preferences[Keys.EqualizerParametric] ?: false)
            EchoAppSettings(
                homeLayout = HomeLayoutPreferences.read(preferences),
                libraryLayout = LibraryLayoutPreferences.read(preferences),
                playerMenuLayout = PlayerMenuPreferences.read(preferences),
                preferOffload = preferences[Keys.PreferOffload] ?: true,
                lastOutputRoute = preferences[Keys.LastOutputRoute] ?: "system",
                dynamicArtworkEnabled = preferences[Keys.DynamicArtworkEnabled] ?: true,
                compactModeEnabled = preferences[Keys.CompactModeEnabled] ?: false,
                dynamicColorEnabled = preferences[Keys.DynamicColorEnabled] ?: false,
                playbackHapticsEnabled = preferences[Keys.PlaybackHapticsEnabled] ?: true,
                performanceMode = EchoPerformanceMode.fromId(preferences[Keys.PerformanceMode]).id,
                trackAudioInfoTagsVisible = preferences[Keys.TrackAudioInfoTagsVisible] ?: true,
                pcHandoffEnabled = preferences[Keys.PcHandoffEnabled] ?: true,
                showLyricsControlDeck = preferences[Keys.ShowLyricsControlDeck] ?: false,
                playerPageStyle = PlayerAppearancePreferences.style(preferences),
                playerTextScale = PlayerAppearancePreferences.textScale(preferences),
                playerArtworkScale = PlayerAppearancePreferences.artworkScale(preferences),
                onlineLyricsEnabled = preferences[Keys.OnlineLyricsEnabled] ?: false,
                lockScreenLyricsEnabled = preferences[Keys.LockScreenLyricsEnabled] ?: true,
                playerOrientationLocked = preferences[Keys.PlayerOrientationLocked] ?: false,
                pauseOnMute = preferences[Keys.PauseOnMute] ?: false,
                lyricsOptions = app.echo.android.model.settings.EchoLyricsOptions(
                    sourceOrder = app.echo.android.model.settings.EchoLyricsOptions.sourcesFromId(preferences[Keys.LyricsSourceOrder]),
                    notificationEnabled = preferences[Keys.LyricsNotificationEnabled] ?: true,
                    statusOverlayEnabled = preferences[Keys.LyricsStatusOverlayEnabled] ?: false,
                    systemStatusBarEnabled = preferences[Keys.LyricsSystemStatusEnabled] ?: false,
                    statusHideTranslation = preferences[Keys.LyricsStatusHideTranslation] ?: true,
                    statusFontSp = preferences[Keys.LyricsStatusFontSp] ?: 12f,
                    statusWidthDp = preferences[Keys.LyricsStatusWidthDp] ?: 180,
                    statusOffsetXDp = preferences[Keys.LyricsStatusOffsetXDp] ?: 80,
                    statusOffsetYDp = preferences[Keys.LyricsStatusOffsetYDp] ?: 0,
                    bluetoothDelayMs = preferences[Keys.LyricsBluetoothDelayMs] ?: 0,
                    translationScale = preferences[Keys.LyricsTranslationScale] ?: 1f,
                    romanizationScale = preferences[Keys.LyricsRomanizationScale] ?: 1f,
                    translationCurrentOnly = preferences[Keys.LyricsTranslationCurrentOnly] ?: false,
                ).normalized,
                floatingLyrics = app.echo.android.model.settings.EchoFloatingLyricsSettings(
                    enabled = preferences[Keys.FloatingLyricsEnabled] ?: false,
                    locked = preferences[Keys.FloatingLyricsLocked] ?: false,
                    fontScale = preferences[Keys.FloatingLyricsFontScale] ?: 1f,
                    offsetY = preferences[Keys.FloatingLyricsOffsetY] ?: -1,
                ).normalized,
                usbExclusiveEnabled = preferences[Keys.UsbExclusiveEnabled] ?: false,
                usbBitPerfectEnabled = preferences[Keys.UsbBitPerfectEnabled] ?: false,
                usbOutputOptions = EchoUsbOutputOptionsCodec.decode(preferences[Keys.UsbOutputOptions]),
                shuffleOptions = EchoShuffleOptions(
                    mode = EchoShuffleMode.fromId(preferences[Keys.ShuffleMode]),
                    spreadArtists = preferences[Keys.ShuffleSpreadArtists] ?: true,
                    recentTrackCount = preferences[Keys.ShuffleRecentTrackCount] ?: 5,
                    playNextBehavior = app.echo.android.model.playback.EchoPlayNextBehavior.fromId(preferences[Keys.PlayNextBehavior]),
                ).normalized,
                trackTransitions = app.echo.android.model.playback.EchoTrackTransitionOptions(
                    fadeEnabled = preferences[Keys.TrackFadeEnabled] ?: false,
                    fadeDurationMs = preferences[Keys.TrackFadeDurationMs] ?: 1500,
                    smartEnabled = preferences[Keys.TrackSmartTransitionEnabled] ?: false,
                    playPauseFadeEnabled = preferences[Keys.ManualPlaybackFade] ?: true,
                ).normalized(),
                usbExclusiveAutoRequestOnStartup = preferences[Keys.UsbExclusiveAutoRequestOnStartup] ?: true,
                audioFocusEnabled = preferences[Keys.AudioFocusEnabled] ?: true,
                audioInterruptionPolicy = app.echo.android.model.playback.EchoAudioInterruptionPolicy.fromId(preferences[Keys.AudioInterruptionPolicy]).id,
                sleepTimerFinishTrack = preferences[Keys.SleepTimerFinishTrack] ?: true,
                stopOnTaskRemoved = preferences[Keys.StopOnTaskRemoved] ?: false,
                pauseOnAudioDisconnect = preferences[Keys.PauseOnAudioDisconnect] ?: true,
                resumeOnAudioReconnect = preferences[Keys.ResumeOnAudioReconnect] ?: false,
                volume = EchoVolumePreferences.read(preferences),
                dsp = app.echo.android.model.playback.EchoDspSettings(
                    preferences[Keys.DspLimiterEnabled] ?: false,
                    preferences[Keys.DspLimiterCeiling] ?: -1f,
                    preferences[Keys.DspCrossfeedEnabled] ?: false,
                    preferences[Keys.DspCrossfeedAmount] ?: 0.3f,
                    app.echo.android.model.playback.EchoCompressorMode.fromId(preferences[Keys.DspCompressor]),
                    hrtfEnabled = preferences[Keys.HrtfEnabled] ?: false,
                    hrtfProfile = preferences[Keys.HrtfProfile] ?: 1,
                    hrtfAmount = preferences[Keys.HrtfAmount] ?: 1f,
                    equalLoudnessEnabled = preferences[Keys.EqualLoudnessEnabled] ?: false,
                    equalLoudnessReferenceDb = preferences[Keys.EqualLoudnessReference] ?: -10f,
                    equalLoudnessBassDb = preferences[Keys.EqualLoudnessBass] ?: 6f,
                    equalLoudnessTrebleDb = preferences[Keys.EqualLoudnessTreble] ?: 3f,
                    soundEffect = app.echo.android.model.playback.EchoSoundEffectSettings.fromStored(preferences[Keys.SoundEffectEnabled] ?: false, preferences[Keys.SoundEffectPreset]),
                ).normalized,
                headphoneCorrection = EchoHeadphoneCorrectionCodec.decode(preferences[Keys.HeadphoneCorrection]),
                equalizerEnabled = preferences[Keys.EqualizerEnabled] ?: false,
                mseb = EchoMsebCodec.decode(preferences[Keys.Mseb]),
                msebUserPresets = EchoMsebPresetCodec.decode(preferences[Keys.MsebUserPresets]),
                equalizerPreset = if (legacyEq.isNotEmpty()) EchoEqualizerPreset.Custom else EchoEqualizerPresets.normalizePresetId(preferences[Keys.EqualizerPreset]),
                equalizerBandGains = parseEqualizerBandGains(
                    preferences[Keys.EqualizerBandGains],
                    EchoEqualizerPresets.normalizePresetId(preferences[Keys.EqualizerPreset]),
                ),
                equalizerPreampDb = (preferences[Keys.EqualizerPreampDb] ?: 0f).coerceIn(-60f, 24f),
                equalizerOptions = app.echo.android.model.playback.EchoEqOptions(preferences[Keys.EqualizerStrength] ?: 100f, preferences[Keys.EqualizerTilt] ?: 0f).normalized,
                equalizerParametric = legacyEq.isNotEmpty() || (preferences[Keys.EqualizerParametric] ?: false),
                equalizerSourceLabel = preferences[Keys.EqualizerSourceLabel],
                equalizerFilters = legacyEq.ifEmpty { parseEqualizerFilters(preferences[Keys.EqualizerFilters]) },
                equalizerUserPresets = EchoEqualizerUserPresetCodec.decode(preferences[Keys.EqualizerUserPresets]),
                equalizerActiveUserPresetId = preferences[Keys.EqualizerActiveUserPresetId]?.trim()?.takeIf { it.isNotEmpty() },
                equalizerDevicePresetIds = EchoOutputDspCodec.decode(preferences[Keys.EqualizerDevicePresetIds]),
                outputAudioProfileKeys = OutputAudioProfilePreferences.keys(preferences),
                opraLastQuery = preferences[Keys.OpraLastQuery]?.trim().orEmpty(),
                channelBalance = EchoChannelBalanceState(
                    enabled = preferences[Keys.ChannelBalanceEnabled] ?: false,
                    balance = EchoChannelBalance.clampBalance(preferences[Keys.ChannelBalance] ?: 0f),
                    leftGainDb = EchoChannelBalance.clampGainDb(preferences[Keys.ChannelBalanceLeftGainDb] ?: 0f),
                    rightGainDb = EchoChannelBalance.clampGainDb(preferences[Keys.ChannelBalanceRightGainDb] ?: 0f),
                    swapLeftRight = preferences[Keys.ChannelBalanceSwap] ?: false,
                    monoMode = EchoChannelBalanceMonoMode.fromId(preferences[Keys.ChannelBalanceMono]),
                    constantPower = preferences[Keys.ChannelBalanceConstantPower] ?: true,
                    invertLeft = preferences[Keys.ChannelBalanceInvertLeft] ?: false,
                    invertRight = preferences[Keys.ChannelBalanceInvertRight] ?: false,
                    leftBandGainsDb = parseChannelBalanceBands(preferences[Keys.ChannelBalanceLeftBands]),
                    rightBandGainsDb = parseChannelBalanceBands(preferences[Keys.ChannelBalanceRightBands]),
                    leftDelayMs = EchoChannelBalance.clampDelayMs(preferences[Keys.ChannelBalanceLeftDelayMs] ?: 0f),
                    rightDelayMs = EchoChannelBalance.clampDelayMs(preferences[Keys.ChannelBalanceRightDelayMs] ?: 0f),
                ).normalized,
                customBackgroundMode = preferences[Keys.CustomBackgroundMode] ?: EchoBackgroundMode.Default,
                customBackgroundUri = preferences[Keys.CustomBackgroundUri],
                startupBackgroundUri = preferences[Keys.StartupBackgroundUri],
                customBackgroundBlur = (preferences[Keys.CustomBackgroundBlur] ?: 24f).coerceIn(0f, 80f),
                customBackgroundBrightness = (preferences[Keys.CustomBackgroundBrightness] ?: 0.88f).coerceIn(0.35f, 1.15f),
                customBackgroundGlass = (preferences[Keys.CustomBackgroundGlass] ?: 0.42f).coerceIn(0.08f, 0.90f),
                customBackgroundScale = (preferences[Keys.CustomBackgroundScale] ?: 1.05f).coerceIn(1.00f, 1.40f),
                customBackgroundPositionX = (preferences[Keys.CustomBackgroundPositionX] ?: 0f).takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f,
                customBackgroundPositionY = (preferences[Keys.CustomBackgroundPositionY] ?: 0f).takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f,
                uiFontFamily = normalizeFontFamilyMode(preferences[Keys.UiFontFamily]),
                uiFontScale = (preferences[Keys.UiFontScale] ?: 1f).coerceIn(0.88f, 1.18f),
                uiDensityScale = (preferences[Keys.UiDensityScale] ?: 1f).coerceIn(0.90f, 1.12f),
                lyricsPageStyle = lyricsStyle.id,
                lyricsFontFamily = normalizeFontFamilyMode(preferences[Keys.LyricsFontFamily]
                    ?: EchoPlayerPageStyle.fromId(PlayerAppearancePreferences.style(preferences)).defaultFontFamily),
                lyricsBackdrop = EchoLyricsBackdrop.fromId(preferences[Keys.LyricsBackdrop]).id,
                lyricsFontScale = (preferences[Keys.LyricsFontScale] ?: 1f).coerceIn(0.50f, 1.28f),
                lyricsColorMode = preferences[Keys.LyricsColorMode] ?: EchoLyricsColorMode.White,
                lyricsAlignment = normalizeLyricsAlignment(preferences[Keys.LyricsAlignment]
                    ?: lyricsStyle.defaultAlignment),
                lyricsLineSpacing = (preferences[Keys.LyricsLineSpacing] ?: 1f).coerceIn(0.50f, 1.38f),
                lyricsBackgroundDim = (preferences[Keys.LyricsBackgroundDim] ?: 0f).coerceIn(0f, 0.78f),
                lyricsWordHighlightEnabled = preferences[Keys.LyricsWordHighlightEnabled] ?: true,
                lyricsEstimatedWordHighlightEnabled = preferences[Keys.LyricsEstimatedWordHighlightEnabled] ?: false,
                lyricsWordHighlightIntensity = (preferences[Keys.LyricsWordHighlightIntensity] ?: 1f).coerceIn(0.45f, 1.35f),
                lyricsWordHighlightStyle = EchoLyricsWordHighlightStyle.fromId(preferences[Keys.LyricsWordHighlightStyle]).id,
                lyricsImmersiveModeEnabled = preferences[Keys.LyricsImmersiveModeEnabled] ?: false,
                lyricsMotionMode = normalizeLyricsMotionMode(preferences[Keys.LyricsMotionMode]),
                lyricsShowTranslation = preferences[Keys.LyricsShowTranslation] ?: true,
                lyricsShowRomanization = preferences[Keys.LyricsShowRomanization] ?: true,
                lyricsFocusGlowEnabled = preferences[Keys.LyricsFocusGlowEnabled] ?: false,
                importedFontUri = preferences[Keys.ImportedFontUri],
                themeMode = themeMode,
                colorTheme = EchoColorTheme.fromId(preferences[Keys.ColorTheme]).id,
                customColors = readCustomColors(preferences),
                savedColorThemes = savedColorThemes,
                appliedSavedColorThemeId = preferences[Keys.AppliedSavedColorThemeId]
                    ?.takeIf { id -> savedColorThemes.any { it.id == id } },
                appLanguage = context.echoAppLanguage(EchoAppLanguage.fromId(preferences[Keys.AppLanguage])),
                scheduledDarkModeEnabled = preferences[Keys.ScheduledDarkModeEnabled] ?: false,
                scheduledDarkStartMinute = (preferences[Keys.ScheduledDarkStartMinute] ?: 22 * 60).coerceIn(0, 23 * 60 + 59),
                scheduledDarkEndMinute = (preferences[Keys.ScheduledDarkEndMinute] ?: 7 * 60).coerceIn(0, 23 * 60 + 59),
                lastFmOptions = app.echo.android.model.settings.LastFmOptions(
                    nowPlayingEnabled = preferences[Keys.LastFmNowPlayingEnabled] ?: true,
                    scrobbleEnabled = preferences[Keys.LastFmScrobbleEnabled] ?: true,
                    loveSyncEnabled = preferences[Keys.LastFmLoveSyncEnabled] ?: false,
                ),
                lastFmEnabled = preferences[Keys.LastFmEnabled] ?: false,
                lastFmApiKey = preferences[Keys.LastFmApiKey],
                lastFmSharedSecret = secrets.takeIfMigrated(
                    EchoSecretKeys.LastFmSharedSecret,
                    preferences[Keys.LastFmSharedSecret],
                ),
                lastFmUsername = preferences[Keys.LastFmUsername],
                lastFmSessionKey = secrets.takeIfMigrated(
                    EchoSecretKeys.LastFmSessionKey,
                    preferences[Keys.LastFmSessionKey],
                ),
                setlistFmApiKey = preferences[Keys.SetlistFmApiKey],
                echoLinkPcAddress = preferences[Keys.EchoLinkPcAddress],
                echoLinkPcToken = secrets.takeIfMigrated(
                    EchoSecretKeys.EchoLinkToken,
                    preferences[Keys.EchoLinkPcToken],
                ),
                echoLinkV2Events = preferences[Keys.EchoLinkV2Events] ?: false,
                echoLinkAutoReconnectEnabled = preferences[Keys.EchoLinkAutoReconnectEnabled] ?: true,
                echoLinkPreferLinkedLibrary = preferences[Keys.EchoLinkPreferLinkedLibrary] ?: true,
                echoLinkSharePhoneLibraryEnabled = preferences[Keys.EchoLinkSharePhoneLibraryEnabled] ?: true,
                echoLinkPhonePresenceEnabled = preferences[Keys.EchoLinkPhonePresenceEnabled] ?: false,
                echoLinkPhoneLibraryPort = readEchoPhoneLibraryPort(preferences),
                echoLinkSavedPcs = echoLinkSavedPcsFromPreferences(
                    raw = preferences[Keys.EchoLinkSavedPcs],
                    currentAddress = preferences[Keys.EchoLinkPcAddress],
                    currentSupportsV2 = preferences[Keys.EchoLinkV2Events] ?: false,
                    currentToken = secrets.takeIfMigrated(
                        EchoSecretKeys.EchoLinkToken,
                        preferences[Keys.EchoLinkPcToken],
                    ),
                    secrets = secrets,
                ),
                replayGainMode = EchoReplayGainMode.fromId(preferences[Keys.ReplayGainMode]).id,
                replayGainEnabled = preferences[Keys.ReplayGainEnabled] ?: false,
                replayGainPreampDb = app.echo.android.model.playback.normalizeReplayGainPreampDb(
                    preferences[Keys.ReplayGainPreampDb] ?: 0f,
                ),
                librarySelectedSource = normalizeLibrarySelectedSource(preferences[Keys.LibrarySelectedSource]),
                libraryScanOptions = decodeLibraryScanOptions(preferences[Keys.LibraryScanOptions]),
                watchedFolderRescanEnabled = preferences[Keys.WatchedFolderRescanEnabled]
                    ?: LibraryFolderWatchPolicy.RescanEnabledByDefault,
                subsonicServerUrl = preferences[Keys.SubsonicServerUrl]
                    ?.let(::normalizeSubsonicBaseUrl)
                    ?.takeIf { it.isNotBlank() },
                subsonicUsername = preferences[Keys.SubsonicUsername],
                subsonicConnections = subsonicConnections,
                subsonicPassword = savedSubsonicConnection(subsonicConnections,
                    preferences[Keys.SubsonicServerUrl], preferences[Keys.SubsonicUsername])?.password
                    ?: secrets.takeIfMigrated(EchoSecretKeys.SubsonicPassword, preferences[Keys.SubsonicPassword]),
                webDavServerUrl = preferences[Keys.WebDavServerUrl],
                webDavUsername = preferences[Keys.WebDavUsername],
                webDavPassword = secrets.takeIfMigrated(
                    EchoSecretKeys.WebDavPassword,
                    preferences[Keys.WebDavPassword],
                ),
                smbServerUrl = preferences[Keys.SmbServerUrl],
                smbUsername = preferences[Keys.SmbUsername],
                smbPassword = preferences[Keys.SmbServerUrl]?.let { secrets.get(EchoSecretKeys.SmbPassword) },
                jellyfinServerUrl = preferences[Keys.JellyfinServerUrl]
                    ?.let(::normalizeJellyfinBaseUrl)
                    ?.takeIf { it.isNotBlank() },
                jellyfinUsername = preferences[Keys.JellyfinUsername],
                jellyfinPassword = secrets.takeIfMigrated(
                    EchoSecretKeys.JellyfinPassword,
                    preferences[Keys.JellyfinPassword],
                ),
                jellyfinAccessToken = secrets.get(EchoSecretKeys.JellyfinAccessToken),
                jellyfinUserId = preferences[Keys.JellyfinUserId],
                listenBrainzEnabled = preferences[Keys.ListenBrainzEnabled] ?: false,
                listenBrainzToken = secrets.takeIfMigrated(
                    EchoSecretKeys.ListenBrainzToken,
                    preferences[Keys.ListenBrainzToken],
                ),
            )
        }

    private fun cacheStartupThemeSnapshot(
        snapshot: EchoStartupThemeSnapshot,
        synchronous: Boolean = false,
    ) {
        if (!synchronous && cachedStartupThemeSnapshot == snapshot) return
        context.writeEchoStartupThemeSnapshot(snapshot, synchronous)
        cachedStartupThemeSnapshot = snapshot
    }

    private fun currentStartupThemeSnapshot(): EchoStartupThemeSnapshot =
        cachedStartupThemeSnapshot ?: context.readEchoStartupThemeSnapshot()

    suspend fun setPlayerMenuLayout(value: app.echo.android.model.settings.EchoPlayerMenuLayout) {
        context.echoSettings.edit { PlayerMenuPreferences.write(it, value) }
    }

    suspend fun setLibraryLayout(value: EchoLibraryLayout) {
        context.echoSettings.edit { LibraryLayoutPreferences.write(it, value) }
    }

    suspend fun setHomeLayout(value: EchoHomeLayout) {
        context.echoSettings.edit { HomeLayoutPreferences.write(it, value) }
    }

    suspend fun setPreferOffload(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.PreferOffload] = enabled }
    }

    suspend fun setLastOutputRoute(route: String) {
        context.echoSettings.edit { it[Keys.LastOutputRoute] = route }
    }

    suspend fun setDynamicArtworkEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.DynamicArtworkEnabled] = enabled }
    }

    suspend fun setCompactModeEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.CompactModeEnabled] = enabled }
    }

    suspend fun setDynamicColorEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.DynamicColorEnabled] = enabled }
    }

    suspend fun setPlaybackHapticsEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.PlaybackHapticsEnabled] = enabled }
    }

    suspend fun setPerformanceMode(value: String) {
        context.echoSettings.edit { it[Keys.PerformanceMode] = EchoPerformanceMode.fromId(value).id }
    }

    suspend fun setTrackAudioInfoTagsVisible(visible: Boolean) {
        context.echoSettings.edit { it[Keys.TrackAudioInfoTagsVisible] = visible }
    }

    suspend fun setPcHandoffEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.PcHandoffEnabled] = enabled }
    }

    suspend fun setShowLyricsControlDeck(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.ShowLyricsControlDeck] = enabled }
    }

    suspend fun setPlayerAppearance(style: String, textScale: Float, artworkScale: Float) {
        context.echoSettings.edit { preferences ->
            PlayerAppearancePreferences.write(preferences, style, textScale, artworkScale)
        }
    }

    suspend fun setOnlineLyricsEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.OnlineLyricsEnabled] = enabled }
    }

    suspend fun setLockScreenLyricsEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LockScreenLyricsEnabled] = enabled }
    }

    suspend fun setPlayerOrientationLocked(value: Boolean) { context.echoSettings.edit { it[Keys.PlayerOrientationLocked] = value } }
    suspend fun setPauseOnMute(value: Boolean) { context.echoSettings.edit { it[Keys.PauseOnMute] = value } }

    suspend fun setLyricsOptions(value: app.echo.android.model.settings.EchoLyricsOptions) {
        val normalized = value.normalized
        context.echoSettings.edit {
            it[Keys.LyricsSourceOrder] = normalized.sourceOrder.joinToString(",") { source -> source.id }
            it[Keys.LyricsNotificationEnabled] = normalized.notificationEnabled
            it[Keys.LyricsStatusOverlayEnabled] = normalized.statusOverlayEnabled
            it[Keys.LyricsSystemStatusEnabled] = normalized.systemStatusBarEnabled
            it[Keys.LyricsStatusHideTranslation] = normalized.statusHideTranslation
            it[Keys.LyricsStatusFontSp] = normalized.statusFontSp
            it[Keys.LyricsStatusWidthDp] = normalized.statusWidthDp
            it[Keys.LyricsStatusOffsetXDp] = normalized.statusOffsetXDp
            it[Keys.LyricsStatusOffsetYDp] = normalized.statusOffsetYDp
            it[Keys.LyricsBluetoothDelayMs] = normalized.bluetoothDelayMs
            it[Keys.LyricsTranslationScale] = normalized.translationScale
            it[Keys.LyricsRomanizationScale] = normalized.romanizationScale
            it[Keys.LyricsTranslationCurrentOnly] = normalized.translationCurrentOnly
        }
    }

    suspend fun setFloatingLyrics(value: app.echo.android.model.settings.EchoFloatingLyricsSettings) {
        val normalized = value.normalized
        context.echoSettings.edit {
            it[Keys.FloatingLyricsEnabled] = normalized.enabled
            it[Keys.FloatingLyricsLocked] = normalized.locked
            it[Keys.FloatingLyricsFontScale] = normalized.fontScale
            it[Keys.FloatingLyricsOffsetY] = normalized.offsetY
        }
    }

    suspend fun setUsbExclusiveEnabled(enabled: Boolean) {
        context.echoSettings.edit {
            it[Keys.UsbExclusiveEnabled] = enabled
            if (!enabled) it[Keys.UsbBitPerfectEnabled] = false
        }
    }

    suspend fun setShuffleOptions(options: EchoShuffleOptions) {
        val normalized = options.normalized
        context.echoSettings.edit {
            it[Keys.ShuffleMode] = normalized.mode.id
            it[Keys.ShuffleSpreadArtists] = normalized.spreadArtists
            it[Keys.ShuffleRecentTrackCount] = normalized.recentTrackCount
            it[Keys.PlayNextBehavior] = normalized.playNextBehavior.id
        }
    }

    suspend fun setTrackTransitions(options: app.echo.android.model.playback.EchoTrackTransitionOptions) {
        val normalized = options.normalized()
        context.echoSettings.edit {
            it[Keys.TrackFadeEnabled] = normalized.fadeEnabled
            it[Keys.TrackFadeDurationMs] = normalized.fadeDurationMs
            it[Keys.TrackSmartTransitionEnabled] = normalized.smartEnabled
            it[Keys.ManualPlaybackFade] = normalized.playPauseFadeEnabled
        }
    }

    suspend fun setUsbVolumePercent(percent: Int) {
        context.echoSettings.edit { prefs ->
            val current = EchoUsbOutputOptionsCodec.decode(prefs[Keys.UsbOutputOptions])
            prefs[Keys.UsbOutputOptions] = EchoUsbOutputOptionsCodec.encode(current.copy(volumePercent = percent.coerceIn(0, 100), volumeStep = null))
        }
    }

    suspend fun setUsbOutputOptions(options: app.echo.android.model.playback.EchoUsbOutputOptions) {
        context.echoSettings.edit { prefs ->
            val current = EchoUsbOutputOptionsCodec.decode(prefs[Keys.UsbOutputOptions])
            // A settings control may carry a snapshot from before the last device change.
            val next = app.echo.android.model.playback.EchoUsbFineVolume.mergeDeviceSnapshot(options, current)
            prefs[Keys.UsbOutputOptions] = EchoUsbOutputOptionsCodec.encode(rememberUsbVolume(next))
        }
    }

    suspend fun setUsbVolumeStep(step: Int) {
        context.echoSettings.edit { prefs ->
            val current = EchoUsbOutputOptionsCodec.decode(prefs[Keys.UsbOutputOptions])
            prefs[Keys.UsbOutputOptions] = EchoUsbOutputOptionsCodec.encode(rememberUsbVolume(current.withVolumeStep(step)))
        }
    }

    suspend fun activateUsbVolumeDevice(key: String?) {
        context.echoSettings.edit { prefs ->
            val current = EchoUsbOutputOptionsCodec.decode(prefs[Keys.UsbOutputOptions])
            if (key == current.volumeDeviceKey) return@edit
            val saved = current.deviceVolumeSteps[key]
            // Reconnection restores attenuation conservatively; never raise the current digital level.
            val restored = saved?.let { current.withVolumeStep(minOf(it, current.effectiveVolumeStep)) } ?: current
            prefs[Keys.UsbOutputOptions] = EchoUsbOutputOptionsCodec.encode(restored.copy(volumeDeviceKey = key))
        }
    }

    private fun rememberUsbVolume(options: app.echo.android.model.playback.EchoUsbOutputOptions): app.echo.android.model.playback.EchoUsbOutputOptions {
        val key = options.volumeDeviceKey ?: return options
        if (options.volumeStep == null) return options
        val records = options.deviceVolumeSteps.toMutableMap().apply { remove(key); put(key, options.effectiveVolumeStep) }
        return options.copy(deviceVolumeSteps = records.entries.toList().takeLast(16).associate { it.toPair() })
    }

    suspend fun setUsbBitPerfectEnabled(enabled: Boolean) {
        context.echoSettings.edit {
            it[Keys.UsbBitPerfectEnabled] = enabled
            if (enabled) it[Keys.UsbExclusiveEnabled] = true
        }
    }

    suspend fun setUsbExclusiveAutoRequestOnStartup(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.UsbExclusiveAutoRequestOnStartup] = enabled }
    }

    suspend fun setVolumeSettings(value: app.echo.android.model.playback.EchoVolumeSettings, expectedRestoreVersion: Long? = null) {
        context.echoSettings.edit { EchoVolumePreferences.write(it, value, expectedRestoreVersion) }
    }

    suspend fun setDspSettings(value: app.echo.android.model.playback.EchoDspSettings) {
        val state = value.normalized
        context.echoSettings.edit {
            it[Keys.DspCompressor] = state.compressor.id
            it[Keys.DspLimiterEnabled] = state.limiterEnabled
            it[Keys.DspLimiterCeiling] = state.limiterCeilingDb
            it[Keys.DspCrossfeedEnabled] = state.crossfeedEnabled
            it[Keys.DspCrossfeedAmount] = state.crossfeedAmount
            it[Keys.HrtfEnabled] = state.hrtfEnabled
            it[Keys.HrtfProfile] = state.hrtfProfile
            it[Keys.HrtfAmount] = state.hrtfAmount
            it[Keys.EqualLoudnessEnabled] = state.equalLoudnessEnabled
            it[Keys.EqualLoudnessReference] = state.equalLoudnessReferenceDb
            it[Keys.EqualLoudnessBass] = state.equalLoudnessBassDb
            it[Keys.EqualLoudnessTreble] = state.equalLoudnessTrebleDb
            it[Keys.SoundEffectEnabled] = state.soundEffect.enabled
            it[Keys.SoundEffectPreset] = state.soundEffect.preset.id
        }
    }

    suspend fun setHeadphoneCorrection(value: app.echo.android.model.playback.EchoHeadphoneCorrectionSettings) {
        val encoded = EchoHeadphoneCorrectionCodec.encode(value)
        context.echoSettings.edit { it[Keys.HeadphoneCorrection] = encoded }
    }

    suspend fun setEqualizerOptions(value: app.echo.android.model.playback.EchoEqOptions) {
        val safe = value.normalized
        context.echoSettings.edit { prefs -> prefs[Keys.EqualizerStrength] = safe.strengthPercent; prefs[Keys.EqualizerTilt] = safe.tiltDb }
    }

    suspend fun setEqualizerEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.EqualizerEnabled] = enabled }
    }

    suspend fun editMsebPresets(transform: (List<app.echo.android.model.playback.EchoMsebUserPreset>) -> List<app.echo.android.model.playback.EchoMsebUserPreset>) {
        context.echoSettings.edit { prefs ->
            val next = transform(EchoMsebPresetCodec.decode(prefs[Keys.MsebUserPresets]))
            require(next.size <= app.echo.android.model.playback.EchoMsebUserPresets.MaxCount)
            prefs[Keys.MsebUserPresets] = EchoMsebPresetCodec.encode(next)
        }
    }

    suspend fun setMseb(state: app.echo.android.model.playback.EchoMsebState) {
        context.echoSettings.edit { it[Keys.Mseb] = EchoMsebCodec.encode(state) }
    }

    suspend fun setEqualizerPreset(presetId: String, preampDb: Float) {
        if (!preampDb.isFinite()) return
        val safePresetId = EchoEqualizerPresets.normalizePresetId(presetId)
        context.echoSettings.edit {
            it[Keys.EqualizerPreset] = safePresetId
            it[Keys.EqualizerBandGains] = formatEqualizerBandGains(
                EchoEqualizerPresets.gainsForPreset(safePresetId),
            )
            clearEqualizerParametric(it)
            // Persist the controller's compensated gain atomically with the preset.
            it[Keys.EqualizerPreampDb] = preampDb.coerceIn(-60f, 24f)
            it.remove(Keys.EqualizerActiveUserPresetId)
        }
    }

    suspend fun setEqualizerBandGains(gainsDb: List<Float>) {
        context.echoSettings.edit {
            it[Keys.EqualizerPreset] = EchoEqualizerPreset.Custom
            it[Keys.EqualizerBandGains] = formatEqualizerBandGains(gainsDb)
            val preamp = it[Keys.EqualizerPreampDb]
            clearEqualizerParametric(it)
            if (preamp != null) it[Keys.EqualizerPreampDb] = preamp
            // Keep active user preset id so "update current" / device binding still work while editing.
        }
    }

    suspend fun setEqualizerPreamp(gainDb: Float) {
        if (!gainDb.isFinite()) return
        context.echoSettings.edit {
            it[Keys.EqualizerPreampDb] = gainDb.coerceIn(-60f, 24f)
        }
    }

    suspend fun setEqualizerParametricConfig(
        gainsDb: List<Float>,
        preampDb: Float,
        filters: List<OpraEqBand>,
        sourceLabel: String?,
        enabled: Boolean = true,
    ) {
        context.echoSettings.edit {
            it[Keys.EqualizerEnabled] = enabled
            it[Keys.EqualizerPreset] = EchoEqualizerPreset.Custom
            it[Keys.EqualizerBandGains] = formatEqualizerBandGains(gainsDb)
            it[Keys.EqualizerPreampDb] = preampDb.coerceIn(-60f, 24f)
            it[Keys.EqualizerParametric] = filters.isNotEmpty()
            it[Keys.EqualizerFilters] = formatEqualizerFilters(filters)
            if (sourceLabel.isNullOrBlank()) {
                it.remove(Keys.EqualizerSourceLabel)
            } else {
                it[Keys.EqualizerSourceLabel] = sourceLabel
            }
        }
    }

    suspend fun resetEqualizer() {
        context.echoSettings.edit {
            it[Keys.EqualizerStrength] = 100f
            it[Keys.EqualizerTilt] = 0f
            it[Keys.EqualizerPreset] = EchoEqualizerPreset.Flat
            it[Keys.EqualizerBandGains] = formatEqualizerBandGains(
                EchoEqualizerPresets.gainsForPreset(EchoEqualizerPreset.Flat),
            )
            clearEqualizerParametric(it)
            it.remove(Keys.EqualizerActiveUserPresetId)
        }
    }

    suspend fun upsertEqualizerUserPreset(preset: EchoEqualizerUserPreset): Boolean {
        var saved = false
        context.echoSettings.edit {
            val current = EchoEqualizerUserPresetCodec.decode(it[Keys.EqualizerUserPresets])
            val next = EchoEqualizerUserPresets.upsert(current, preset) ?: return@edit
            it[Keys.EqualizerUserPresets] = EchoEqualizerUserPresetCodec.encode(next)
            saved = true
        }
        return saved
    }

    suspend fun renameEqualizerUserPreset(id: String, name: String) {
        context.echoSettings.edit {
            val current = EchoEqualizerUserPresetCodec.decode(it[Keys.EqualizerUserPresets])
            it[Keys.EqualizerUserPresets] = EchoEqualizerUserPresetCodec.encode(
                EchoEqualizerUserPresets.rename(current, id, name, System.currentTimeMillis()),
            )
        }
    }

    suspend fun deleteEqualizerUserPreset(id: String) {
        context.echoSettings.edit {
            val current = EchoEqualizerUserPresetCodec.decode(it[Keys.EqualizerUserPresets])
            it[Keys.EqualizerUserPresets] = EchoEqualizerUserPresetCodec.encode(
                EchoEqualizerUserPresets.remove(current, id),
            )
            if (it[Keys.EqualizerActiveUserPresetId] == id) {
                it.remove(Keys.EqualizerActiveUserPresetId)
            }
        }
    }

    suspend fun saveOutputAudioProfile(key: String) = OutputAudioProfilePreferences.save(context, key)
    suspend fun removeOutputAudioProfile(key: String) = OutputAudioProfilePreferences.remove(context, key)
    suspend fun activateOutputAudioProfile(key: String) = OutputAudioProfilePreferences.activate(context, key)

    suspend fun bindEqualizerPresetToDevice(key: String, presetId: String) {
        context.echoSettings.edit {
            val current = EchoOutputDspCodec.decode(it[Keys.EqualizerDevicePresetIds])
            it[Keys.EqualizerDevicePresetIds] = EchoOutputDspCodec.encode(
                EchoOutputDspPolicy.bind(current, key, presetId),
            )
        }
    }

    suspend fun unbindEqualizerPresetFromDevice(key: String) {
        context.echoSettings.edit {
            val current = EchoOutputDspCodec.decode(it[Keys.EqualizerDevicePresetIds])
            it[Keys.EqualizerDevicePresetIds] = EchoOutputDspCodec.encode(
                EchoOutputDspPolicy.unbind(current, key),
            )
        }
    }

    suspend fun setEqualizerActiveUserPresetId(id: String?) {
        context.echoSettings.edit {
            val trimmed = id?.trim().orEmpty()
            if (trimmed.isEmpty()) {
                it.remove(Keys.EqualizerActiveUserPresetId)
            } else {
                it[Keys.EqualizerActiveUserPresetId] = trimmed
            }
        }
    }

    suspend fun setOpraLastQuery(query: String) {
        context.echoSettings.edit {
            val trimmed = query.trim()
            if (trimmed.isEmpty()) {
                it.remove(Keys.OpraLastQuery)
            } else {
                it[Keys.OpraLastQuery] = trimmed.take(EchoEqualizerUserPresets.MaxNameLength * 2)
            }
        }
    }

    suspend fun importEqualizerBundle(presets: List<EchoEqualizerUserPreset>, conflict: app.echo.android.model.playback.EchoEqImportConflict) {
        context.echoSettings.edit { preferences ->
            val current = EchoEqualizerUserPresetCodec.decode(preferences[Keys.EqualizerUserPresets])
            val merged = app.echo.android.model.playback.EchoEqBundleCodec.merge(current, presets, conflict, System.currentTimeMillis())
            preferences[Keys.EqualizerUserPresets] = EchoEqualizerUserPresetCodec.encode(merged)
        }
    }

    suspend fun applyEqualizerUserPreset(preset: EchoEqualizerUserPreset) {
        val normalized = EchoEqualizerUserPresets.normalize(preset) ?: return
        if (normalized.fromOpra) { setHeadphoneCorrection(app.echo.android.model.playback.EchoHeadphoneCorrectionSettings.fromFavorite(normalized)); return }
        context.echoSettings.edit {
            it[Keys.EqualizerEnabled] = true
            it[Keys.EqualizerStrength] = normalized.options.strengthPercent
            it[Keys.EqualizerTilt] = normalized.options.tiltDb
            it[Keys.EqualizerActiveUserPresetId] = normalized.id
            it[Keys.EqualizerPreampDb] = normalized.preampDb
            if (normalized.parametric) {
                it[Keys.EqualizerPreset] = EchoEqualizerPreset.Custom
                it[Keys.EqualizerBandGains] = formatEqualizerBandGains(normalized.gainsDb)
                it[Keys.EqualizerParametric] = true
                it[Keys.EqualizerFilters] = formatEqualizerFilters(normalized.filters)
                val sourceLabel = normalized.sourceLabel
                if (sourceLabel.isNullOrBlank()) {
                    it.remove(Keys.EqualizerSourceLabel)
                } else {
                    it[Keys.EqualizerSourceLabel] = sourceLabel
                }
            } else {
                it[Keys.EqualizerPreset] = normalized.graphicPresetId
                it[Keys.EqualizerBandGains] = formatEqualizerBandGains(
                    if (normalized.graphicPresetId == EchoEqualizerPreset.Custom) {
                        normalized.gainsDb
                    } else {
                        EchoEqualizerPresets.gainsForPreset(normalized.graphicPresetId)
                    },
                )
                it[Keys.EqualizerParametric] = false
                it.remove(Keys.EqualizerSourceLabel)
                it.remove(Keys.EqualizerFilters)
            }
        }
    }

    suspend fun setChannelBalance(state: EchoChannelBalanceState) {
        val normalized = state.normalized
        context.echoSettings.edit {
            it[Keys.ChannelBalanceEnabled] = normalized.enabled
            it[Keys.ChannelBalance] = normalized.balance
            it[Keys.ChannelBalanceLeftGainDb] = normalized.leftGainDb
            it[Keys.ChannelBalanceRightGainDb] = normalized.rightGainDb
            it[Keys.ChannelBalanceSwap] = normalized.swapLeftRight
            it[Keys.ChannelBalanceMono] = normalized.monoMode.id
            it[Keys.ChannelBalanceConstantPower] = normalized.constantPower
            it[Keys.ChannelBalanceInvertLeft] = normalized.invertLeft
            it[Keys.ChannelBalanceInvertRight] = normalized.invertRight
            it[Keys.ChannelBalanceLeftBands] = formatChannelBalanceBands(normalized.leftBandGainsDb)
            it[Keys.ChannelBalanceRightBands] = formatChannelBalanceBands(normalized.rightBandGainsDb)
            it[Keys.ChannelBalanceLeftDelayMs] = normalized.leftDelayMs
            it[Keys.ChannelBalanceRightDelayMs] = normalized.rightDelayMs
        }
    }

    private fun clearEqualizerParametric(preferences: MutablePreferences) {
        preferences[Keys.EqualizerPreampDb] = 0f
        preferences[Keys.EqualizerParametric] = false
        preferences.remove(Keys.EqualizerSourceLabel)
        preferences.remove(Keys.EqualizerFilters)
    }

    suspend fun setCustomBackground(mode: String, uri: String?) {
        context.echoSettings.edit {
            it[Keys.CustomBackgroundMode] = mode
            if (uri.isNullOrBlank()) {
                it.remove(Keys.CustomBackgroundUri)
            } else {
                it[Keys.CustomBackgroundUri] = uri
            }
        }
    }

    suspend fun setStartupBackgroundUri(uri: String?) {
        val safeUri = uri?.takeIf { it.isNotBlank() }
        context.echoSettings.edit { preferences ->
            if (safeUri == null) preferences.remove(Keys.StartupBackgroundUri)
            else preferences[Keys.StartupBackgroundUri] = safeUri
        }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(startupBackgroundUri = safeUri),
            synchronous = true,
        )
    }

    suspend fun setCustomBackgroundStyle(style: EchoBackgroundStyle) {
        context.echoSettings.edit {
            it[Keys.CustomBackgroundBlur] = style.blur
            it[Keys.CustomBackgroundBrightness] = style.brightness
            it[Keys.CustomBackgroundGlass] = style.glass
            it[Keys.CustomBackgroundScale] = style.scale
        }
    }

    suspend fun setCustomBackgroundBlur(value: Float) {
        context.echoSettings.edit { it[Keys.CustomBackgroundBlur] = value.coerceIn(0f, 80f) }
    }

    suspend fun setCustomBackgroundBrightness(value: Float) {
        context.echoSettings.edit { it[Keys.CustomBackgroundBrightness] = value.coerceIn(0.35f, 1.15f) }
    }

    suspend fun setCustomBackgroundGlass(value: Float) {
        context.echoSettings.edit { it[Keys.CustomBackgroundGlass] = value.coerceIn(0.08f, 0.90f) }
    }

    suspend fun setCustomBackgroundPositionX(value: Float) {
        context.echoSettings.edit { it[Keys.CustomBackgroundPositionX] = value.takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f }
    }

    suspend fun setCustomBackgroundPositionY(value: Float) {
        context.echoSettings.edit { it[Keys.CustomBackgroundPositionY] = value.takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f }
    }

    suspend fun setCustomBackgroundScale(value: Float) {
        context.echoSettings.edit { it[Keys.CustomBackgroundScale] = value.coerceIn(1.00f, 1.40f) }
    }

    suspend fun setUiFontFamily(value: String) {
        context.echoSettings.edit { it[Keys.UiFontFamily] = normalizeFontFamilyMode(value) }
    }

    suspend fun setUiFontScale(value: Float) {
        context.echoSettings.edit { it[Keys.UiFontScale] = value.coerceIn(0.88f, 1.18f) }
    }

    suspend fun setUiDensityScale(value: Float) {
        context.echoSettings.edit { it[Keys.UiDensityScale] = value.coerceIn(0.90f, 1.12f) }
    }

    suspend fun setLyricsPageStyle(value: String) {
        // Legacy callers select the same shared style as the song-details control.
        val style = EchoPlayerPageStyle.fromId(value)
        context.echoSettings.edit { preferences ->
            PlayerAppearancePreferences.write(preferences, style.id,
                PlayerAppearancePreferences.textScale(preferences), PlayerAppearancePreferences.artworkScale(preferences))
        }
    }

    suspend fun setLyricsFontFamily(value: String) {
        context.echoSettings.edit { it[Keys.LyricsFontFamily] = normalizeFontFamilyMode(value) }
    }

    suspend fun setLyricsFontScale(value: Float) {
        context.echoSettings.edit { it[Keys.LyricsFontScale] = value.coerceIn(0.50f, 1.28f) }
    }

    suspend fun setLyricsColorMode(value: String) {
        context.echoSettings.edit { it[Keys.LyricsColorMode] = value }
    }

    suspend fun setLyricsBackdrop(value: String) {
        context.echoSettings.edit { it[Keys.LyricsBackdrop] = EchoLyricsBackdrop.fromId(value).id }
    }

    suspend fun setLyricsAlignment(value: String) {
        context.echoSettings.edit { it[Keys.LyricsAlignment] = normalizeLyricsAlignment(value) }
    }

    suspend fun setLyricsLineSpacing(value: Float) {
        context.echoSettings.edit { it[Keys.LyricsLineSpacing] = value.coerceIn(0.50f, 1.38f) }
    }

    suspend fun setLyricsBackgroundDim(value: Float) {
        context.echoSettings.edit { it[Keys.LyricsBackgroundDim] = value.coerceIn(0f, 0.78f) }
    }

    suspend fun setLyricsWordHighlightEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LyricsWordHighlightEnabled] = enabled }
    }

    suspend fun setLyricsEstimatedWordHighlightEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LyricsEstimatedWordHighlightEnabled] = enabled }
    }

    suspend fun setLyricsWordHighlightIntensity(value: Float) {
        context.echoSettings.edit { it[Keys.LyricsWordHighlightIntensity] = value.coerceIn(0.45f, 1.35f) }
    }

    suspend fun setLyricsWordHighlightStyle(value: String) {
        context.echoSettings.edit { it[Keys.LyricsWordHighlightStyle] = EchoLyricsWordHighlightStyle.fromId(value).id }
    }

    suspend fun setLyricsImmersiveModeEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LyricsImmersiveModeEnabled] = enabled }
    }

    suspend fun setLyricsMotionMode(value: String) {
        context.echoSettings.edit { it[Keys.LyricsMotionMode] = normalizeLyricsMotionMode(value) }
    }

    suspend fun setLyricsShowTranslation(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LyricsShowTranslation] = enabled }
    }

    suspend fun setLyricsShowRomanization(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LyricsShowRomanization] = enabled }
    }

    suspend fun setLyricsFocusGlowEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LyricsFocusGlowEnabled] = enabled }
    }

    suspend fun setImportedFontUri(uri: String?) {
        context.echoSettings.edit {
            if (uri.isNullOrBlank()) {
                it.remove(Keys.ImportedFontUri)
                if (it[Keys.UiFontFamily] == EchoFontFamilyMode.Imported) {
                    it[Keys.UiFontFamily] = EchoFontFamilyMode.System
                }
                if (it[Keys.LyricsFontFamily] == EchoFontFamilyMode.Imported) {
                    it[Keys.LyricsFontFamily] = EchoFontFamilyMode.System
                }
            } else {
                it[Keys.ImportedFontUri] = uri
            }
        }
    }

    suspend fun setThemeMode(value: String) {
        val safeValue = normalizeThemeMode(value)
        context.echoSettings.edit { preferences ->
            preferences[Keys.ThemeMode] = safeValue
        }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(themeMode = safeValue),
            synchronous = true,
        )
    }

    suspend fun setColorTheme(value: String) {
        val safeValue = EchoColorTheme.fromId(value).id
        context.echoSettings.edit { prefs ->
            prefs[Keys.ColorTheme] = safeValue
            if (safeValue != EchoColorTheme.Custom.id) prefs.remove(Keys.AppliedSavedColorThemeId)
        }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(colorTheme = safeValue),
            synchronous = true,
        )
    }

    suspend fun setCustomColors(colors: EchoCustomColors) {
        val safe = colors.normalized()
        context.echoSettings.edit { prefs ->
            prefs.putCustomColors(safe)
            prefs[Keys.ColorTheme] = EchoColorTheme.Custom.id
            val saved = EchoSavedColorThemeCodec.decode(prefs[Keys.SavedColorThemes])
            val applied = prefs[Keys.AppliedSavedColorThemeId]
            if (saved.none { it.id == applied && it.colors == safe }) {
                prefs.remove(Keys.AppliedSavedColorThemeId)
            }
        }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(
                colorTheme = EchoColorTheme.Custom.id,
                customColors = safe,
            ),
            synchronous = true,
        )
    }

    suspend fun saveCustomColorTheme(name: String): EchoSavedColorThemeResult {
        val normalizedName = EchoSavedColorThemes.normalizeName(name)
            ?: return EchoSavedColorThemeResult.InvalidName
        var result = EchoSavedColorThemeResult.InvalidName
        var colorsForSnapshot = EchoCustomColors.Default
        context.echoSettings.edit { prefs ->
            val colors = readCustomColors(prefs)
            colorsForSnapshot = colors
            val current = EchoSavedColorThemeCodec.decode(prefs[Keys.SavedColorThemes])
            val existing = current.firstOrNull { it.name.equals(normalizedName, ignoreCase = true) }
            val theme = EchoSavedColorTheme(
                id = existing?.id ?: java.util.UUID.randomUUID().toString(),
                name = normalizedName,
                colors = colors,
            )
            val next = EchoSavedColorThemes.upsert(current, theme)
            if (next == null) {
                result = EchoSavedColorThemeResult.Full
            } else {
                prefs[Keys.SavedColorThemes] = EchoSavedColorThemeCodec.encode(next)
                prefs[Keys.AppliedSavedColorThemeId] = existing?.id ?: theme.id
                prefs[Keys.ColorTheme] = EchoColorTheme.Custom.id
                prefs.putCustomColors(colors)
                result = if (existing != null) {
                    EchoSavedColorThemeResult.Updated
                } else {
                    EchoSavedColorThemeResult.Saved
                }
            }
        }
        if (result == EchoSavedColorThemeResult.Saved || result == EchoSavedColorThemeResult.Updated) {
            cacheStartupThemeSnapshot(
                currentStartupThemeSnapshot().copy(
                    colorTheme = EchoColorTheme.Custom.id,
                    customColors = colorsForSnapshot,
                ),
                synchronous = true,
            )
        }
        return result
    }

    suspend fun applySavedColorTheme(id: String) {
        var applied: EchoCustomColors? = null
        context.echoSettings.edit { prefs ->
            val theme = EchoSavedColorThemeCodec.decode(prefs[Keys.SavedColorThemes])
                .firstOrNull { it.id == id }
                ?: return@edit
            prefs.putCustomColors(theme.colors)
            prefs[Keys.ColorTheme] = EchoColorTheme.Custom.id
            prefs[Keys.AppliedSavedColorThemeId] = theme.id
            applied = theme.colors
        }
        applied?.let { colors ->
            cacheStartupThemeSnapshot(
                currentStartupThemeSnapshot().copy(
                    colorTheme = EchoColorTheme.Custom.id,
                    customColors = colors,
                ),
                synchronous = true,
            )
        }
    }

    suspend fun deleteSavedColorTheme(id: String) {
        context.echoSettings.edit { prefs ->
            val saved = EchoSavedColorThemeCodec.decode(prefs[Keys.SavedColorThemes])
            prefs[Keys.SavedColorThemes] = EchoSavedColorThemeCodec.encode(
                EchoSavedColorThemes.remove(saved, id),
            )
            if (prefs[Keys.AppliedSavedColorThemeId] == id) prefs.remove(Keys.AppliedSavedColorThemeId)
        }
    }

    private fun readCustomColors(preferences: androidx.datastore.preferences.core.Preferences): EchoCustomColors =
        EchoCustomColors.fromStored(
            preferences[Keys.CustomAccent],
            preferences[Keys.CustomSecondary],
            preferences[Keys.CustomBackground],
        )

    private fun MutablePreferences.putCustomColors(colors: EchoCustomColors) {
        val safe = colors.normalized()
        this[Keys.CustomAccent] = safe.accent
        this[Keys.CustomSecondary] = safe.secondary
        this[Keys.CustomBackground] = safe.background
    }

    fun persistAppLanguageSnapshot(value: String) {
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(appLanguage = EchoAppLanguage.fromId(value)),
            synchronous = true,
        )
    }

    suspend fun setAppLanguage(value: String) {
        val safeValue = EchoAppLanguage.fromId(value)
        context.echoSettings.edit { it[Keys.AppLanguage] = safeValue }
        persistAppLanguageSnapshot(safeValue)
    }

    suspend fun setScheduledDarkModeEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.ScheduledDarkModeEnabled] = enabled }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(scheduledDarkModeEnabled = enabled),
            synchronous = true,
        )
    }

    suspend fun setScheduledDarkStartMinute(value: Int) {
        val safeValue = value.coerceIn(0, 23 * 60 + 59)
        context.echoSettings.edit { it[Keys.ScheduledDarkStartMinute] = safeValue }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(scheduledDarkStartMinute = safeValue),
            synchronous = true,
        )
    }

    suspend fun setScheduledDarkEndMinute(value: Int) {
        val safeValue = value.coerceIn(0, 23 * 60 + 59)
        context.echoSettings.edit { it[Keys.ScheduledDarkEndMinute] = safeValue }
        cacheStartupThemeSnapshot(
            currentStartupThemeSnapshot().copy(scheduledDarkEndMinute = safeValue),
            synchronous = true,
        )
    }

    suspend fun setLastFmOptions(options: app.echo.android.model.settings.LastFmOptions) {
        context.echoSettings.edit {
            it[Keys.LastFmNowPlayingEnabled] = options.nowPlayingEnabled
            it[Keys.LastFmScrobbleEnabled] = options.scrobbleEnabled
            it[Keys.LastFmLoveSyncEnabled] = options.loveSyncEnabled
        }
    }

    suspend fun setLastFmEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.LastFmEnabled] = enabled }
    }

    suspend fun setLastFmCredentials(
        apiKey: String,
        sharedSecret: String,
        username: String,
        sessionKey: String,
    ) {
        context.echoSettings.edit {
            secrets.set(EchoSecretKeys.LastFmSharedSecret, sharedSecret)
            secrets.set(EchoSecretKeys.LastFmSessionKey, sessionKey)
            check(secrets.get(EchoSecretKeys.LastFmSessionKey) == sessionKey.trim() &&
                secrets.get(EchoSecretKeys.LastFmSharedSecret) == sharedSecret.trim()) {
                "Unable to save Last.fm credentials securely"
            }
            it[Keys.LastFmApiKey] = apiKey.trim()
            it.remove(Keys.LastFmSharedSecret)
            it[Keys.LastFmUsername] = username.trim()
            it.remove(Keys.LastFmSessionKey)
            it[Keys.LastFmEnabled] = true
        }
    }

    suspend fun setSetlistFmApiKey(apiKey: String?) {
        context.echoSettings.edit {
            val trimmed = apiKey?.trim().orEmpty()
            if (trimmed.isEmpty()) it.remove(Keys.SetlistFmApiKey) else it[Keys.SetlistFmApiKey] = trimmed
        }
    }

    suspend fun clearLastFmSession(expectedSessionKey: String) {
        context.echoSettings.edit {
            if (secrets.get(EchoSecretKeys.LastFmSessionKey) != expectedSessionKey) return@edit
            secrets.set(EchoSecretKeys.LastFmSessionKey, null)
            it.remove(Keys.LastFmUsername)
            it.remove(Keys.LastFmSessionKey)
        }
    }

    suspend fun clearLastFmCredentials() {
        context.echoSettings.edit {
            secrets.set(EchoSecretKeys.LastFmSessionKey, null)
            secrets.set(EchoSecretKeys.LastFmSharedSecret, null)
            it[Keys.LastFmEnabled] = false
            it.remove(Keys.LastFmUsername)
            it.remove(Keys.LastFmSessionKey)
            it.remove(Keys.LastFmSharedSecret)
        }
    }

    suspend fun setEchoLinkPcEndpoint(
        address: String,
        token: String,
        supportsV2Events: Boolean = false,
        name: String? = null,
    ) {
        val safeAddress = address.trim().trimEnd('/')
        val safeToken = token.trim()
        if (safeAddress.isBlank()) {
            clearEchoLinkPcEndpoint()
            return
        }
        secrets.set(EchoSecretKeys.EchoLinkToken, safeToken)
        secrets.set(EchoSecretKeys.echoLinkTokenKey(safeAddress), safeToken)
        context.echoSettings.edit {
            val previousAddress = it[Keys.EchoLinkPcAddress]
            val previousV2 = it[Keys.EchoLinkV2Events] ?: false
            var saved = EchoSavedPcCodec.decode(it[Keys.EchoLinkSavedPcs])
            if (!previousAddress.isNullOrBlank() &&
                previousAddress.trim().trimEnd('/').lowercase() != safeAddress.lowercase()
            ) {
                val previousName = saved.firstOrNull {
                    endpoint -> endpoint.id == previousAddress.trim().trimEnd('/').lowercase()
                }?.name ?: previousAddress
                saved = EchoSavedPcCodec.upsert(
                    saved,
                    app.echo.android.model.connect.EchoSavedPcEndpoint(
                        address = previousAddress.trim().trimEnd('/'),
                        name = previousName,
                        supportsV2Events = previousV2,
                    ),
                )
            }
            val existingName = saved.firstOrNull { endpoint -> endpoint.id == safeAddress.lowercase() }?.name
            saved = EchoSavedPcCodec.upsert(
                saved,
                app.echo.android.model.connect.EchoSavedPcEndpoint(
                    address = safeAddress,
                    name = name?.trim()?.takeIf { label -> label.isNotBlank() } ?: existingName ?: safeAddress,
                    supportsV2Events = supportsV2Events,
                ),
            )
            it[Keys.EchoLinkPcAddress] = safeAddress
            it.remove(Keys.EchoLinkPcToken)
            it[Keys.EchoLinkV2Events] = supportsV2Events
            it[Keys.EchoLinkSavedPcs] = EchoSavedPcCodec.encode(saved)
        }
    }

    suspend fun setReplayGainMode(mode: String) {
        context.echoSettings.edit {
            it[Keys.ReplayGainMode] = EchoReplayGainMode.fromId(mode).id
        }
    }

    suspend fun setReplayGain(enabled: Boolean, preampDb: Float) {
        context.echoSettings.edit {
            it[Keys.ReplayGainEnabled] = enabled
            it[Keys.ReplayGainPreampDb] = app.echo.android.model.playback.normalizeReplayGainPreampDb(preampDb)
        }
    }

    suspend fun setAudioFocusEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.AudioFocusEnabled] = enabled }
    }

    /** Reset this audio-output group in one edit; leave other playback preferences alone. */
    suspend fun resetAudioOutputSettings() {
        context.echoSettings.edit {
            it.remove(Keys.AudioFocusEnabled)
            it.remove(Keys.AudioInterruptionPolicy)
            it.remove(Keys.ReplayGainEnabled)
            it.remove(Keys.ReplayGainMode)
            it.remove(Keys.ReplayGainPreampDb)
            it.remove(Keys.ManualPlaybackFade)
            it.remove(Keys.TrackFadeEnabled)
            it.remove(Keys.TrackFadeDurationMs)
            it.remove(Keys.TrackSmartTransitionEnabled)
        }
    }

    suspend fun setAudioInterruptionPolicy(value: String) {
        context.echoSettings.edit { it[Keys.AudioInterruptionPolicy] = app.echo.android.model.playback.EchoAudioInterruptionPolicy.fromId(value).id }
    }

    suspend fun setStopOnTaskRemoved(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.StopOnTaskRemoved] = enabled }
    }

    suspend fun setSleepTimerFinishTrack(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.SleepTimerFinishTrack] = enabled }
    }

    suspend fun setPauseOnAudioDisconnect(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.PauseOnAudioDisconnect] = enabled }
    }

    suspend fun setResumeOnAudioReconnect(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.ResumeOnAudioReconnect] = enabled }
    }

    suspend fun setEchoLinkAutoReconnectEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.EchoLinkAutoReconnectEnabled] = enabled }
    }

    suspend fun setEchoLinkPreferLinkedLibrary(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.EchoLinkPreferLinkedLibrary] = enabled }
    }

    suspend fun setEchoLinkPhoneLibraryPort(port: Int) {
        context.echoSettings.edit { writeEchoPhoneLibraryPort(it, port) }
    }

    suspend fun setEchoLinkSharePhoneLibraryEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.EchoLinkSharePhoneLibraryEnabled] = enabled }
    }

    suspend fun setEchoLinkPhonePresenceEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.EchoLinkPhonePresenceEnabled] = enabled }
    }

    suspend fun setLibrarySelectedSource(source: String) {
        context.echoSettings.edit {
            it[Keys.LibrarySelectedSource] = normalizeLibrarySelectedSource(source)
        }
    }

    val libraryScanOptionsFlow: Flow<LibraryScanOptions> = context.echoSettings.data
        .map { decodeLibraryScanOptions(it[Keys.LibraryScanOptions]) }
        .distinctUntilChanged()

    suspend fun libraryScanOptions(): LibraryScanOptions = libraryScanOptionsFlow.first()

    suspend fun setLibraryScanOptions(options: LibraryScanOptions) {
        context.echoSettings.edit { it[Keys.LibraryScanOptions] = encodeLibraryScanOptions(options) }
    }

    suspend fun setWatchedFolderRescanEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.WatchedFolderRescanEnabled] = enabled }
    }


    suspend fun watchedFolderRescanEnabled(): Boolean =
        context.echoSettings.data.first()[Keys.WatchedFolderRescanEnabled]
            ?: LibraryFolderWatchPolicy.RescanEnabledByDefault

    suspend fun localLibraryIndexCleared(): Boolean =
        context.echoSettings.data.first()[Keys.LocalLibraryIndexCleared] ?: false

    suspend fun setLocalLibraryIndexCleared(cleared: Boolean) {
        context.echoSettings.edit { it[Keys.LocalLibraryIndexCleared] = cleared }
    }

    suspend fun watchedLibraryTrees(): List<WatchedLibraryTree> =
        parseWatchedLibraryTrees(context.echoSettings.data.first()[Keys.WatchedLibraryTrees])

    val watchedLibraryTreesFlow: Flow<List<WatchedLibraryTree>> = context.echoSettings.data
        .map { parseWatchedLibraryTrees(it[Keys.WatchedLibraryTrees]) }
        .distinctUntilChanged()

    val observedLibraryTreeUris: Flow<List<String>> = context.echoSettings.data
        .map { preferences ->
            val enabled = preferences[Keys.WatchedFolderRescanEnabled] ?: LibraryFolderWatchPolicy.RescanEnabledByDefault
            if (enabled) parseWatchedLibraryTrees(preferences[Keys.WatchedLibraryTrees])
                .filter { it.rules.watch }.map { it.uri }.sorted()
            else emptyList()
        }.distinctUntilChanged()

    suspend fun removeWatchedLibraryTree(uri: String) {
        context.echoSettings.edit { prefs ->
            val remaining = parseWatchedLibraryTrees(prefs[Keys.WatchedLibraryTrees]).filterNot { it.uri == uri }
            if (remaining.isEmpty()) prefs.remove(Keys.WatchedLibraryTrees)
            else prefs[Keys.WatchedLibraryTrees] = formatWatchedLibraryTrees(remaining)
        }
    }

    suspend fun rememberWatchedLibraryTree(uri: String, documentId: String, rules: LibraryFolderScanRules? = null) {
        context.echoSettings.edit { prefs ->
            val current = parseWatchedLibraryTrees(prefs[Keys.WatchedLibraryTrees])
            val normalizedId = LibraryFolderWatchPolicy.normalizeDocumentId(documentId)
            val existing = current.firstOrNull { it.uri == uri || it.documentId == normalizedId }
            if (existing != null && rules == null) return@edit
            if (existing == null && current.size >= LibraryFolderWatchPolicy.MaxTrees) {
                check(rules == null) { "Music folder limit reached" }
                return@edit
            }
            val tree = if (existing == null) {
                WatchedLibraryTree(uri, normalizedId, rules = rules ?: LibraryFolderScanRules())
            } else {
                existing.copy(uri = uri, rules = requireNotNull(rules))
            }
            prefs[Keys.WatchedLibraryTrees] = formatWatchedLibraryTrees(
                LibraryFolderWatchPolicy.remember(current, tree, keepNested = true),
            )
        }
    }

    suspend fun pruneWatchedLibraryTrees(grantedUris: Set<String>): List<WatchedLibraryTree> {
        var remaining = emptyList<WatchedLibraryTree>()
        context.echoSettings.edit { prefs ->
            remaining = LibraryFolderWatchPolicy.pruneRevoked(parseWatchedLibraryTrees(prefs[Keys.WatchedLibraryTrees]), grantedUris)
            prefs[Keys.WatchedLibraryTrees] = formatWatchedLibraryTrees(remaining)
        }
        return remaining
    }

    suspend fun markWatchedLibraryTreeScanned(uri: String, epochMs: Long, succeeded: Boolean) {
        context.echoSettings.edit { prefs ->
            val current = parseWatchedLibraryTrees(prefs[Keys.WatchedLibraryTrees])
            prefs[Keys.WatchedLibraryTrees] = formatWatchedLibraryTrees(
                LibraryFolderWatchPolicy.markScanned(current, uri, epochMs, succeeded),
            )
        }
    }

    suspend fun setWatchedLibraryTrees(trees: List<WatchedLibraryTree>) {
        val encoded = formatWatchedLibraryTrees(trees)
        context.echoSettings.edit { prefs ->
            if (encoded == "[]") {
                prefs.remove(Keys.WatchedLibraryTrees)
            } else {
                prefs[Keys.WatchedLibraryTrees] = encoded
            }
        }
    }

    suspend fun savePlaybackSession(session: EchoSavedPlaybackSession?) {
        if (session == null || session.queue.isEmpty() || session.currentIndex !in session.queue.indices) {
            context.echoSettings.edit { it.remove(Keys.LastPlaybackSession) }
            context.echoPlaybackResumeSettings.edit { it.remove(PlaybackResumeKey) }
            cachedPlaybackQueueIdentity = null
            playbackQueueIdentityLoaded = true
            return
        }

        val queueIdentity = session.playbackQueueIdentity()
        val savedQueueIdentity = if (playbackQueueIdentityLoaded) {
            cachedPlaybackQueueIdentity
        } else {
            context.echoSettings.data.first()[Keys.LastPlaybackSession]
                ?.let(::parsePlaybackSession)
                ?.playbackQueueIdentity()
                .also {
                    cachedPlaybackQueueIdentity = it
                    playbackQueueIdentityLoaded = true
                }
        }
        if (savedQueueIdentity != queueIdentity) {
            context.echoSettings.edit { it[Keys.LastPlaybackSession] = session.toPreferenceValue() }
            cachedPlaybackQueueIdentity = queueIdentity
            playbackQueueIdentityLoaded = true
        }
        context.echoPlaybackResumeSettings.edit {
            val previous = if (session.shuffleResume == null) it[PlaybackResumeKey]?.let(::parsePlaybackResume) else null
            val retained = previous?.takeIf { resume ->
                resume.queueIdentity == queueIdentity && resume.currentIndex == session.currentIndex &&
                    resume.shuffleEnabled == session.shuffleEnabled
            }?.shuffleResume
            it[PlaybackResumeKey] = session.copy(shuffleResume = session.shuffleResume ?: retained)
                .toResumePreferenceValue(queueIdentity)
        }
    }

    suspend fun getSavedPlaybackSession(): EchoSavedPlaybackSession? {
        val savedSession = context.echoSettings.data.first()[Keys.LastPlaybackSession]
            ?.let(::parsePlaybackSession)
            ?: return null
        cachedPlaybackQueueIdentity = savedSession.playbackQueueIdentity()
        playbackQueueIdentityLoaded = true
        val savedResume = context.echoPlaybackResumeSettings.data.first()[PlaybackResumeKey]
            ?.let(::parsePlaybackResume)
        // Retain the stored identity so the next playback save writes recovered CUE ranges.
        return savedSession.restorePlaybackSession(savedResume) { ids ->
            withContext(Dispatchers.IO) {
                EchoLibraryDatabase.create(context).trackDao().getTracksByIds(ids)
            }
        }
    }

    suspend fun clearEchoLinkPcEndpoint() {
        val current = context.echoSettings.data.first()[Keys.EchoLinkPcAddress]
        if (!current.isNullOrBlank()) {
            forgetSavedEchoLinkPc(current)
            return
        }
        secrets.set(EchoSecretKeys.EchoLinkToken, null)
        context.echoSettings.edit {
            it.remove(Keys.EchoLinkPcAddress)
            it.remove(Keys.EchoLinkPcToken)
            it.remove(Keys.EchoLinkV2Events)
        }
    }

    suspend fun forgetSavedEchoLinkPc(address: String) {
        val safeAddress = address.trim().trimEnd('/')
        if (safeAddress.isBlank()) return
        secrets.set(EchoSecretKeys.echoLinkTokenKey(safeAddress), null)
        context.echoSettings.edit {
            val currentAddress = it[Keys.EchoLinkPcAddress]?.trim()?.trimEnd('/')
            val saved = EchoSavedPcCodec.remove(
                EchoSavedPcCodec.decode(it[Keys.EchoLinkSavedPcs]),
                safeAddress,
            )
            if (saved.isEmpty()) {
                it.remove(Keys.EchoLinkSavedPcs)
            } else {
                it[Keys.EchoLinkSavedPcs] = EchoSavedPcCodec.encode(saved)
            }
            if (currentAddress?.lowercase() == safeAddress.lowercase()) {
                secrets.set(EchoSecretKeys.EchoLinkToken, null)
                it.remove(Keys.EchoLinkPcAddress)
                it.remove(Keys.EchoLinkPcToken)
                it.remove(Keys.EchoLinkV2Events)
            }
        }
    }

    suspend fun setSubsonicCredentials(
        serverUrl: String,
        username: String,
        password: String,
    ) {
        context.echoSettings.edit {
            val normalizedUrl = normalizeSubsonicBaseUrl(serverUrl)
            val saved = decodeSubsonicConnections(secrets.get(EchoSecretKeys.SubsonicConnections)).toMutableList()
            val previousUrl = it[Keys.SubsonicServerUrl]
            val previousUser = it[Keys.SubsonicUsername]
            val previousPassword = savedSubsonicConnection(saved, previousUrl, previousUser)?.password
                ?: secrets.takeIfMigrated(EchoSecretKeys.SubsonicPassword, it[Keys.SubsonicPassword])
            if (!previousUrl.isNullOrBlank() && !previousUser.isNullOrBlank() && !previousPassword.isNullOrBlank()) {
                val previous = SubsonicEndpoint(previousUrl, previousUser, previousPassword)
                saved.removeAll { row -> row.sourceId == previous.sourceId }; saved.add(0, previous)
            }
            if (normalizedUrl.isBlank() || username.isBlank() || password.isBlank()) {
                secrets.set(EchoSecretKeys.SubsonicPassword, null)
                it.remove(Keys.SubsonicServerUrl)
                it.remove(Keys.SubsonicUsername)
                it.remove(Keys.SubsonicPassword)
            } else {
                val incoming = SubsonicEndpoint(normalizedUrl, username.trim(), password)
                saved.removeAll { row -> row.sourceId == incoming.sourceId }; saved.add(0, incoming)
                require(saved.size <= 32) { "Too many saved Subsonic connections" }
                secrets.set(EchoSecretKeys.SubsonicConnections, encodeSubsonicConnections(saved))
                secrets.set(EchoSecretKeys.SubsonicPassword, password)
                it[Keys.SubsonicServerUrl] = normalizedUrl
                it[Keys.SubsonicUsername] = username.trim()
                it.remove(Keys.SubsonicPassword)
            }
        }
    }

    suspend fun clearSubsonicCredentials() {
        context.echoSettings.edit {
            val url = it[Keys.SubsonicServerUrl]
            val user = it[Keys.SubsonicUsername]
            val source = if (url != null && user != null) SubsonicEndpoint(url, user, "").sourceId else null
            val saved = decodeSubsonicConnections(secrets.get(EchoSecretKeys.SubsonicConnections))
            secrets.set(EchoSecretKeys.SubsonicConnections, encodeSubsonicConnections(saved.filterNot { row -> row.sourceId == source }))
            secrets.set(EchoSecretKeys.SubsonicPassword, null)
            it.remove(Keys.SubsonicServerUrl)
            it.remove(Keys.SubsonicUsername)
            it.remove(Keys.SubsonicPassword)
        }
    }

    suspend fun setWebDavCredentials(
        serverUrl: String,
        username: String,
        password: String,
    ) {
        context.echoSettings.edit {
            val normalizedUrl = serverUrl.trim().trimEnd('/')
            if (normalizedUrl.isBlank()) {
                secrets.set(EchoSecretKeys.WebDavPassword, null)
                it.remove(Keys.WebDavServerUrl)
                it.remove(Keys.WebDavUsername)
                it.remove(Keys.WebDavPassword)
            } else {
                require(username.isBlank() && password.isBlank() || username.isNotBlank() && password.isNotBlank())
                secrets.set(EchoSecretKeys.WebDavPassword, password.takeIf { it.isNotBlank() })
                it[Keys.WebDavServerUrl] = normalizedUrl
                it[Keys.WebDavUsername] = username.trim()
                it.remove(Keys.WebDavPassword)
            }
        }
    }

    /** 用户名可以留空（访客）；此时不保存密码。 */
    suspend fun setSmbCredentials(
        serverUrl: String,
        username: String,
        password: String,
    ) {
        val normalizedUrl = serverUrl.trim().trimEnd('/', '\\')
        if (normalizedUrl.isBlank()) {
            clearSmbCredentials()
            return
        }
        secrets.set(EchoSecretKeys.SmbPassword, password.takeIf { username.isNotBlank() && it.isNotEmpty() })
        context.echoSettings.edit {
            it[Keys.SmbServerUrl] = normalizedUrl
            if (username.isBlank()) it.remove(Keys.SmbUsername) else it[Keys.SmbUsername] = username.trim()
        }
    }

    suspend fun clearSmbCredentials() {
        secrets.set(EchoSecretKeys.SmbPassword, null)
        context.echoSettings.edit {
            it.remove(Keys.SmbServerUrl)
            it.remove(Keys.SmbUsername)
        }
    }

    suspend fun clearWebDavCredentials() {
        secrets.set(EchoSecretKeys.WebDavPassword, null)
        context.echoSettings.edit {
            it.remove(Keys.WebDavServerUrl)
            it.remove(Keys.WebDavUsername)
            it.remove(Keys.WebDavPassword)
        }
    }

    suspend fun setJellyfinCredentials(
        serverUrl: String,
        username: String,
        password: String,
        accessToken: String? = null,
        userId: String? = null,
    ) {
        context.echoSettings.edit {
            val normalizedUrl = normalizeJellyfinBaseUrl(serverUrl)
            if (normalizedUrl.isBlank() || username.isBlank() || password.isBlank()) {
                secrets.set(EchoSecretKeys.JellyfinPassword, null)
                secrets.set(EchoSecretKeys.JellyfinAccessToken, null)
                it.remove(Keys.JellyfinServerUrl)
                it.remove(Keys.JellyfinUsername)
                it.remove(Keys.JellyfinPassword)
                it.remove(Keys.JellyfinUserId)
            } else {
                secrets.set(EchoSecretKeys.JellyfinPassword, password)
                secrets.set(EchoSecretKeys.JellyfinAccessToken, accessToken)
                it[Keys.JellyfinServerUrl] = normalizedUrl
                it[Keys.JellyfinUsername] = username.trim()
                it.remove(Keys.JellyfinPassword)
                val safeUserId = userId?.trim()?.takeIf { id -> id.isNotEmpty() }
                if (safeUserId == null) {
                    it.remove(Keys.JellyfinUserId)
                } else {
                    it[Keys.JellyfinUserId] = safeUserId
                }
            }
        }
    }

    suspend fun clearJellyfinCredentials() {
        secrets.set(EchoSecretKeys.JellyfinPassword, null)
        secrets.set(EchoSecretKeys.JellyfinAccessToken, null)
        context.echoSettings.edit {
            it.remove(Keys.JellyfinServerUrl)
            it.remove(Keys.JellyfinUsername)
            it.remove(Keys.JellyfinPassword)
            it.remove(Keys.JellyfinUserId)
        }
    }

    suspend fun setListenBrainzEnabled(enabled: Boolean) {
        context.echoSettings.edit { it[Keys.ListenBrainzEnabled] = enabled }
    }

    suspend fun setListenBrainzToken(token: String) {
        val safeToken = token.trim()
        if (safeToken.isBlank()) {
            clearListenBrainzToken()
            return
        }
        secrets.set(EchoSecretKeys.ListenBrainzToken, safeToken)
        context.echoSettings.edit {
            it.remove(Keys.ListenBrainzToken)
            it[Keys.ListenBrainzEnabled] = true
        }
    }

    suspend fun clearListenBrainzToken() {
        secrets.set(EchoSecretKeys.ListenBrainzToken, null)
        context.echoSettings.edit {
            it[Keys.ListenBrainzEnabled] = false
            it.remove(Keys.ListenBrainzToken)
        }
    }

    suspend fun applyBackupSettings(backup: app.echo.android.model.backup.EchoBackupSettings) {
        context.echoSettings.edit { prefs ->
            backup.themeMode?.let { prefs[Keys.ThemeMode] = it }
            backup.libraryLayout?.let { LibraryLayoutPreferences.write(prefs, it) }
            backup.homeLayout?.let { HomeLayoutPreferences.write(prefs, it) }
            PlayerAppearancePreferences.restore(prefs, backup.playerPageStyle, backup.lyricsPageStyle,
                backup.playerTextScale, backup.playerArtworkScale)
            backup.backgroundBlur?.let { prefs[Keys.CustomBackgroundBlur] = it.coerceIn(0f,80f) }
            backup.backgroundBrightness?.let { prefs[Keys.CustomBackgroundBrightness] = it.coerceIn(.35f,1.15f) }
            backup.backgroundGlass?.let { prefs[Keys.CustomBackgroundGlass] = it.coerceIn(.08f,.9f) }
            backup.backgroundScale?.let { prefs[Keys.CustomBackgroundScale] = it.coerceIn(1f,1.4f) }
            backup.backgroundPositionX?.let { prefs[Keys.CustomBackgroundPositionX] = it.takeIf { value -> value.isFinite() }?.coerceIn(-1f, 1f) ?: 0f }
            backup.backgroundPositionY?.let { prefs[Keys.CustomBackgroundPositionY] = it.takeIf { value -> value.isFinite() }?.coerceIn(-1f, 1f) ?: 0f }
            backup.colorTheme?.let { prefs[Keys.ColorTheme] = EchoColorTheme.fromId(it).id }
            backup.customAccent?.let { prefs[Keys.CustomAccent] = it.toEchoOpaqueColor() }
            backup.customSecondary?.let { prefs[Keys.CustomSecondary] = it.toEchoOpaqueColor() }
            backup.customBackground?.let { prefs[Keys.CustomBackground] = it.toEchoOpaqueColor() }
            backup.savedColorThemes?.let { themes ->
                prefs[Keys.SavedColorThemes] = EchoSavedColorThemeCodec.encode(themes)
            }
            backup.appliedSavedColorThemeId?.let { id ->
                if (id.isBlank()) prefs.remove(Keys.AppliedSavedColorThemeId) else prefs[Keys.AppliedSavedColorThemeId] = id
            }
            backup.appLanguage?.let { prefs[Keys.AppLanguage] = it }
            backup.performanceMode?.let { prefs[Keys.PerformanceMode] = it }
            backup.dynamicColorEnabled?.let { prefs[Keys.DynamicColorEnabled] = it }
            backup.dynamicArtworkEnabled?.let { prefs[Keys.DynamicArtworkEnabled] = it }
            backup.compactModeEnabled?.let { prefs[Keys.CompactModeEnabled] = it }
            backup.scheduledDarkModeEnabled?.let { prefs[Keys.ScheduledDarkModeEnabled] = it }
            backup.scheduledDarkStartMinute?.let { prefs[Keys.ScheduledDarkStartMinute] = it }
            backup.scheduledDarkEndMinute?.let { prefs[Keys.ScheduledDarkEndMinute] = it }
            backup.playbackHapticsEnabled?.let { prefs[Keys.PlaybackHapticsEnabled] = it }
            backup.pcHandoffEnabled?.let { prefs[Keys.PcHandoffEnabled] = it }
            backup.showLyricsControlDeck?.let { prefs[Keys.ShowLyricsControlDeck] = it }
            backup.onlineLyricsEnabled?.let { prefs[Keys.OnlineLyricsEnabled] = it }
            backup.lockScreenLyricsEnabled?.let { prefs[Keys.LockScreenLyricsEnabled] = it }
            backup.usbExclusiveEnabled?.let { prefs[Keys.UsbExclusiveEnabled] = it }
            backup.usbBitPerfectEnabled?.let { prefs[Keys.UsbBitPerfectEnabled] = it }
            backup.usbOutputOptions?.let { prefs[Keys.UsbOutputOptions] = EchoUsbOutputOptionsCodec.encode(it) }
            backup.usbExclusiveAutoRequestOnStartup?.let { prefs[Keys.UsbExclusiveAutoRequestOnStartup] = it }
            backup.stopOnTaskRemoved?.let { prefs[Keys.StopOnTaskRemoved] = it }
            backup.pauseOnAudioDisconnect?.let { prefs[Keys.PauseOnAudioDisconnect] = it }
            backup.resumeOnAudioReconnect?.let { prefs[Keys.ResumeOnAudioReconnect] = it }
            backup.trackAudioInfoTagsVisible?.let { prefs[Keys.TrackAudioInfoTagsVisible] = it }
            backup.audioFocusEnabled?.let { prefs[Keys.AudioFocusEnabled] = it }
            backup.audioInterruptionPolicy?.let { prefs[Keys.AudioInterruptionPolicy] = app.echo.android.model.playback.EchoAudioInterruptionPolicy.fromId(it).id }
            backup.replayGainEnabled?.let { prefs[Keys.ReplayGainEnabled] = it }
            backup.replayGainMode?.let { prefs[Keys.ReplayGainMode] = it }
            backup.replayGainPreampDb?.let { prefs[Keys.ReplayGainPreampDb] = it }
            backup.volume?.let { EchoVolumePreferences.restore(prefs, it) }
            backup.shuffleMode?.let { prefs[Keys.ShuffleMode] = EchoShuffleMode.fromId(it).id }
            backup.playNextBehavior?.let { prefs[Keys.PlayNextBehavior] = app.echo.android.model.playback.EchoPlayNextBehavior.fromId(it).id }
            backup.shuffleSpreadArtists?.let { prefs[Keys.ShuffleSpreadArtists] = it }
            backup.shuffleRecentTrackCount?.let { prefs[Keys.ShuffleRecentTrackCount] = it.coerceIn(0, EchoShuffleOptions.MaxRecentTracks) }
            backup.trackTransitions?.normalized()?.let { transitions ->
                prefs[Keys.TrackFadeEnabled] = transitions.fadeEnabled
                prefs[Keys.TrackFadeDurationMs] = transitions.fadeDurationMs
                prefs[Keys.TrackSmartTransitionEnabled] = transitions.smartEnabled
                prefs[Keys.ManualPlaybackFade] = transitions.playPauseFadeEnabled
            }
            backup.equalizerEnabled?.let { prefs[Keys.EqualizerEnabled] = it }
            backup.compressorMode?.let { prefs[Keys.DspCompressor] = app.echo.android.model.playback.EchoCompressorMode.fromId(it).id }
            backup.dsp?.normalized?.let { state ->
                prefs[Keys.DspLimiterEnabled] = state.limiterEnabled
                prefs[Keys.DspLimiterCeiling] = state.limiterCeilingDb
                prefs[Keys.DspCrossfeedEnabled] = state.crossfeedEnabled
                prefs[Keys.DspCrossfeedAmount] = state.crossfeedAmount
                prefs[Keys.DspCompressor] = state.compressor.id
                prefs[Keys.HrtfEnabled] = state.hrtfEnabled
                prefs[Keys.HrtfProfile] = state.hrtfProfile
                prefs[Keys.HrtfAmount] = state.hrtfAmount
                prefs[Keys.EqualLoudnessEnabled] = state.equalLoudnessEnabled
                prefs[Keys.EqualLoudnessReference] = state.equalLoudnessReferenceDb
                prefs[Keys.EqualLoudnessBass] = state.equalLoudnessBassDb
                prefs[Keys.EqualLoudnessTreble] = state.equalLoudnessTrebleDb
                prefs[Keys.SoundEffectEnabled] = state.soundEffect.enabled
                prefs[Keys.SoundEffectPreset] = state.soundEffect.preset.id
            }
            backup.mseb?.let { prefs[Keys.Mseb] = EchoMsebCodec.encode(it) }
            backup.msebUserPresets?.let { prefs[Keys.MsebUserPresets] = EchoMsebPresetCodec.encode(it) }
            backup.equalizerPreset?.let { prefs[Keys.EqualizerPreset] = it }
            backup.equalizerBandGains?.let { prefs[Keys.EqualizerBandGains] = formatEqualizerBandGains(it) }
            backup.headphoneCorrection?.let { prefs[Keys.HeadphoneCorrection] = EchoHeadphoneCorrectionCodec.encode(it) }
            backup.equalizerOptions?.normalized?.let { prefs[Keys.EqualizerStrength] = it.strengthPercent; prefs[Keys.EqualizerTilt] = it.tiltDb }
            backup.equalizerPreampDb?.let { prefs[Keys.EqualizerPreampDb] = it }
            backup.equalizerParametric?.let { prefs[Keys.EqualizerParametric] = it }
            backup.equalizerSourceLabel?.let { label ->
                if (label.isBlank()) prefs.remove(Keys.EqualizerSourceLabel) else prefs[Keys.EqualizerSourceLabel] = label
            }
            backup.equalizerFilters?.let { prefs[Keys.EqualizerFilters] = formatEqualizerFilters(it) }
            backup.equalizerUserPresets?.let { presets ->
                prefs[Keys.EqualizerUserPresets] = EchoEqualizerUserPresetCodec.encode(presets)
            }
            backup.equalizerActiveUserPresetId?.let { id ->
                if (id.isBlank()) prefs.remove(Keys.EqualizerActiveUserPresetId) else prefs[Keys.EqualizerActiveUserPresetId] = id
            }
            backup.equalizerDevicePresetIds?.let { bindings ->
                prefs[Keys.EqualizerDevicePresetIds] = EchoOutputDspCodec.encode(bindings)
            }
            backup.opraLastQuery?.let { query ->
                if (query.isBlank()) prefs.remove(Keys.OpraLastQuery) else prefs[Keys.OpraLastQuery] = query
            }
            backup.channelBalance?.normalized?.let { state ->
                prefs[Keys.ChannelBalanceEnabled] = state.enabled
                prefs[Keys.ChannelBalance] = state.balance
                prefs[Keys.ChannelBalanceLeftGainDb] = state.leftGainDb
                prefs[Keys.ChannelBalanceRightGainDb] = state.rightGainDb
                prefs[Keys.ChannelBalanceSwap] = state.swapLeftRight
                prefs[Keys.ChannelBalanceMono] = state.monoMode.id
                prefs[Keys.ChannelBalanceConstantPower] = state.constantPower
                prefs[Keys.ChannelBalanceInvertLeft] = state.invertLeft
                prefs[Keys.ChannelBalanceInvertRight] = state.invertRight
                prefs[Keys.ChannelBalanceLeftBands] = formatChannelBalanceBands(state.leftBandGainsDb)
                prefs[Keys.ChannelBalanceRightBands] = formatChannelBalanceBands(state.rightBandGainsDb)
                prefs[Keys.ChannelBalanceLeftDelayMs] = state.leftDelayMs
                prefs[Keys.ChannelBalanceRightDelayMs] = state.rightDelayMs
            }
            backup.lyricsFontFamily?.let { prefs[Keys.LyricsFontFamily] = it }
            backup.lyricsFontScale?.let { prefs[Keys.LyricsFontScale] = it }
            backup.playerOrientationLocked?.let { prefs[Keys.PlayerOrientationLocked] = it }
            backup.pauseOnMute?.let { prefs[Keys.PauseOnMute] = it }
            backup.lyricsTranslationCurrentOnly?.let { prefs[Keys.LyricsTranslationCurrentOnly] = it }
            backup.lyricsTranslationScale?.let { prefs[Keys.LyricsTranslationScale] = app.echo.android.model.settings.EchoLyricsOptions.secondaryScale(it) }
            backup.lyricsRomanizationScale?.let { prefs[Keys.LyricsRomanizationScale] = app.echo.android.model.settings.EchoLyricsOptions.secondaryScale(it) }
            backup.lyricsColorMode?.let { prefs[Keys.LyricsColorMode] = it }
            backup.lyricsAlignment?.let { prefs[Keys.LyricsAlignment] = it }
            backup.lyricsLineSpacing?.let { prefs[Keys.LyricsLineSpacing] = it }
            backup.lyricsBackgroundDim?.let { prefs[Keys.LyricsBackgroundDim] = it }
            backup.lyricsWordHighlightEnabled?.let { prefs[Keys.LyricsWordHighlightEnabled] = it }
            backup.lyricsEstimatedWordHighlightEnabled?.let { prefs[Keys.LyricsEstimatedWordHighlightEnabled] = it }
            backup.lyricsWordHighlightIntensity?.let { prefs[Keys.LyricsWordHighlightIntensity] = it }
            backup.lyricsWordHighlightStyle?.let { prefs[Keys.LyricsWordHighlightStyle] = EchoLyricsWordHighlightStyle.fromId(it).id }
            backup.lyricsImmersiveModeEnabled?.let { prefs[Keys.LyricsImmersiveModeEnabled] = it }
            backup.lyricsMotionMode?.let { prefs[Keys.LyricsMotionMode] = it }
            backup.lyricsShowTranslation?.let { prefs[Keys.LyricsShowTranslation] = it }
            backup.lyricsShowRomanization?.let { prefs[Keys.LyricsShowRomanization] = it }
            backup.lyricsFocusGlowEnabled?.let { prefs[Keys.LyricsFocusGlowEnabled] = it }
            backup.uiFontFamily?.let { prefs[Keys.UiFontFamily] = it }
            backup.uiFontScale?.let { prefs[Keys.UiFontScale] = it }
            backup.uiDensityScale?.let { prefs[Keys.UiDensityScale] = it }
        }
    }

    private object Keys {
        val LocalLibraryIndexCleared = booleanPreferencesKey("local_library_index_cleared")
        val LibraryScanOptions = stringPreferencesKey("library_scan_options")
        val PreferOffload = booleanPreferencesKey("prefer_offload")
        val LastOutputRoute = stringPreferencesKey("last_output_route")
        val DynamicArtworkEnabled = booleanPreferencesKey("dynamic_artwork_enabled")
        val CompactModeEnabled = booleanPreferencesKey("compact_mode_enabled")
        val DynamicColorEnabled = booleanPreferencesKey("dynamic_color_enabled")
        val PlaybackHapticsEnabled = booleanPreferencesKey("playback_haptics_enabled")
        val PerformanceMode = stringPreferencesKey("performance_mode")
        val TrackAudioInfoTagsVisible = booleanPreferencesKey("track_audio_info_tags_visible")
        val PcHandoffEnabled = booleanPreferencesKey("pc_handoff_enabled")
        val ShowLyricsControlDeck = booleanPreferencesKey("show_lyrics_control_deck")
        val OnlineLyricsEnabled = booleanPreferencesKey("online_lyrics_enabled")
        val LockScreenLyricsEnabled = booleanPreferencesKey("lock_screen_lyrics_enabled")
        val LyricsSourceOrder = stringPreferencesKey("lyrics_source_order")
        val LyricsNotificationEnabled = booleanPreferencesKey("lyrics_notification_enabled")
        val LyricsStatusOverlayEnabled = booleanPreferencesKey("lyrics_status_overlay_enabled")
        val LyricsSystemStatusEnabled = booleanPreferencesKey("lyrics_system_status_enabled")
        val LyricsStatusHideTranslation = booleanPreferencesKey("lyrics_status_hide_translation")
        val LyricsStatusFontSp = floatPreferencesKey("lyrics_status_font_sp")
        val LyricsStatusWidthDp = intPreferencesKey("lyrics_status_width_dp")
        val LyricsStatusOffsetXDp = intPreferencesKey("lyrics_status_offset_x_dp")
        val LyricsStatusOffsetYDp = intPreferencesKey("lyrics_status_offset_y_dp")
        val PlayerOrientationLocked = booleanPreferencesKey("player_orientation_locked")
        val PauseOnMute = booleanPreferencesKey("pause_on_mute")
        val LyricsTranslationCurrentOnly = booleanPreferencesKey("lyrics_translation_current_only")
        val LyricsBluetoothDelayMs = intPreferencesKey("lyrics_bluetooth_delay_ms")
        val LyricsTranslationScale = floatPreferencesKey("lyrics_translation_scale")
        val LyricsRomanizationScale = floatPreferencesKey("lyrics_romanization_scale")
        val FloatingLyricsEnabled = booleanPreferencesKey("floating_lyrics_enabled")
        val FloatingLyricsLocked = booleanPreferencesKey("floating_lyrics_locked")
        val FloatingLyricsFontScale = floatPreferencesKey("floating_lyrics_font_scale")
        val FloatingLyricsOffsetY = intPreferencesKey("floating_lyrics_offset_y")
        val UsbExclusiveEnabled = booleanPreferencesKey("usb_exclusive_enabled")
        val UsbOutputOptions = stringPreferencesKey("usb_output_options")
        val UsbBitPerfectEnabled = booleanPreferencesKey("usb_bit_perfect_enabled")
        val ShuffleMode = stringPreferencesKey("shuffle_mode")
        val PlayNextBehavior = stringPreferencesKey("play_next_behavior")
        val ShuffleSpreadArtists = booleanPreferencesKey("shuffle_spread_artists")
        val ShuffleRecentTrackCount = intPreferencesKey("shuffle_recent_track_count")
        val TrackFadeEnabled = booleanPreferencesKey("track_fade_enabled")
        val TrackFadeDurationMs = intPreferencesKey("track_fade_duration_ms")
        val ManualPlaybackFade = booleanPreferencesKey("manual_playback_fade")
        val TrackSmartTransitionEnabled = booleanPreferencesKey("track_smart_transition")
        val UsbExclusiveAutoRequestOnStartup = booleanPreferencesKey("usb_exclusive_auto_request_on_startup")
        val AudioFocusEnabled = booleanPreferencesKey("audio_focus_enabled")
        val AudioInterruptionPolicy = stringPreferencesKey("audio_interruption_policy")
        val SleepTimerFinishTrack = booleanPreferencesKey("sleep_timer_finish_track")
        val StopOnTaskRemoved = booleanPreferencesKey("stop_on_task_removed")
        val PauseOnAudioDisconnect = booleanPreferencesKey("pause_on_audio_disconnect")
        val ResumeOnAudioReconnect = booleanPreferencesKey("resume_on_audio_reconnect")
        val DspCompressor = stringPreferencesKey("dsp_compressor")
        val DspLimiterEnabled = booleanPreferencesKey("dsp_limiter_enabled")
        val DspLimiterCeiling = floatPreferencesKey("dsp_limiter_ceiling")
        val DspCrossfeedEnabled = booleanPreferencesKey("dsp_crossfeed_enabled")
        val DspCrossfeedAmount = floatPreferencesKey("dsp_crossfeed_amount")
        val HrtfEnabled = booleanPreferencesKey("dsp_hrtf_enabled")
        val HrtfProfile = intPreferencesKey("dsp_hrtf_profile")
        val HrtfAmount = floatPreferencesKey("dsp_hrtf_amount")
        val EqualLoudnessEnabled = booleanPreferencesKey("dsp_equal_loudness_enabled")
        val EqualLoudnessReference = floatPreferencesKey("dsp_equal_loudness_reference")
        val EqualLoudnessBass = floatPreferencesKey("dsp_equal_loudness_bass")
        val EqualLoudnessTreble = floatPreferencesKey("dsp_equal_loudness_treble")
        val SoundEffectEnabled = booleanPreferencesKey("dsp_sound_effect_enabled")
        val SoundEffectPreset = stringPreferencesKey("dsp_sound_effect_preset")
        val HeadphoneCorrection = stringPreferencesKey("headphone_correction_v1")
        val EqualizerEnabled = booleanPreferencesKey("equalizer_enabled")
        val MsebUserPresets = stringPreferencesKey("mseb_user_presets")
        val Mseb = stringPreferencesKey("mseb")
        val EqualizerPreset = stringPreferencesKey("equalizer_preset")
        val EqualizerBandGains = stringPreferencesKey("equalizer_band_gains")
        val EqualizerPreampDb = floatPreferencesKey("equalizer_preamp_db")
        val EqualizerStrength = floatPreferencesKey("equalizer_strength_percent")
        val EqualizerTilt = floatPreferencesKey("equalizer_tilt_db")
        val EqualizerParametric = booleanPreferencesKey("equalizer_parametric")
        val EqualizerSourceLabel = stringPreferencesKey("equalizer_source_label")
        val EqualizerFilters = stringPreferencesKey("equalizer_filters")
        val EqualizerUserPresets = stringPreferencesKey("equalizer_user_presets")
        val EqualizerActiveUserPresetId = stringPreferencesKey("equalizer_active_user_preset_id")
        val EqualizerDevicePresetIds = stringPreferencesKey("equalizer_device_preset_ids")
        val OpraLastQuery = stringPreferencesKey("opra_last_query")
        val ChannelBalanceEnabled = booleanPreferencesKey("channel_balance_enabled")
        val ChannelBalance = floatPreferencesKey("channel_balance")
        val ChannelBalanceLeftGainDb = floatPreferencesKey("channel_balance_left_gain_db")
        val ChannelBalanceRightGainDb = floatPreferencesKey("channel_balance_right_gain_db")
        val ChannelBalanceSwap = booleanPreferencesKey("channel_balance_swap")
        val ChannelBalanceMono = stringPreferencesKey("channel_balance_mono")
        val ChannelBalanceConstantPower = booleanPreferencesKey("channel_balance_constant_power")
        val ChannelBalanceInvertLeft = booleanPreferencesKey("channel_balance_invert_left")
        val ChannelBalanceInvertRight = booleanPreferencesKey("channel_balance_invert_right")
        val ChannelBalanceLeftBands = stringPreferencesKey("channel_balance_left_bands")
        val ChannelBalanceRightBands = stringPreferencesKey("channel_balance_right_bands")
        val ChannelBalanceLeftDelayMs = floatPreferencesKey("channel_balance_left_delay_ms")
        val ChannelBalanceRightDelayMs = floatPreferencesKey("channel_balance_right_delay_ms")
        val CustomBackgroundMode = stringPreferencesKey("custom_background_mode")
        val CustomBackgroundUri = stringPreferencesKey("custom_background_uri")
        val StartupBackgroundUri = stringPreferencesKey("startup_background_uri")
        val CustomBackgroundBlur = floatPreferencesKey("custom_background_blur")
        val CustomBackgroundBrightness = floatPreferencesKey("custom_background_brightness")
        val CustomBackgroundGlass = floatPreferencesKey("custom_background_glass")
        val CustomBackgroundScale = floatPreferencesKey("custom_background_scale")
        val CustomBackgroundPositionX = floatPreferencesKey("custom_background_position_x")
        val CustomBackgroundPositionY = floatPreferencesKey("custom_background_position_y")
        val UiFontFamily = stringPreferencesKey("ui_font_family")
        val UiFontScale = floatPreferencesKey("ui_font_scale")
        val UiDensityScale = floatPreferencesKey("ui_density_scale")
        val LyricsPageStyle = stringPreferencesKey("lyrics_page_style")
        val LyricsBackdrop = stringPreferencesKey("lyrics_backdrop")
        val LyricsFontFamily = stringPreferencesKey("lyrics_font_family")
        val LyricsFontScale = floatPreferencesKey("lyrics_font_scale")
        val LyricsColorMode = stringPreferencesKey("lyrics_color_mode")
        val LyricsAlignment = stringPreferencesKey("lyrics_alignment")
        val LyricsLineSpacing = floatPreferencesKey("lyrics_line_spacing")
        val LyricsBackgroundDim = floatPreferencesKey("lyrics_background_dim")
        val LyricsWordHighlightEnabled = booleanPreferencesKey("lyrics_word_highlight_enabled")
        val LyricsEstimatedWordHighlightEnabled = booleanPreferencesKey("lyrics_estimated_word_highlight_enabled")
        val LyricsWordHighlightIntensity = floatPreferencesKey("lyrics_word_highlight_intensity")
        val LyricsWordHighlightStyle = stringPreferencesKey("lyrics_word_highlight_style")
        val LyricsImmersiveModeEnabled = booleanPreferencesKey("lyrics_immersive_mode_enabled")
        val LyricsMotionMode = stringPreferencesKey("lyrics_motion_mode")
        val LyricsShowTranslation = booleanPreferencesKey("lyrics_show_translation")
        val LyricsShowRomanization = booleanPreferencesKey("lyrics_show_romanization")
        val LyricsFocusGlowEnabled = booleanPreferencesKey("lyrics_focus_glow_enabled")
        val ImportedFontUri = stringPreferencesKey("imported_font_uri")
        val ThemeMode = stringPreferencesKey("theme_mode")
        val ColorTheme = stringPreferencesKey("color_theme")
        val CustomAccent = intPreferencesKey("custom_accent")
        val CustomSecondary = intPreferencesKey("custom_secondary")
        val CustomBackground = intPreferencesKey("custom_background")
        val SavedColorThemes = stringPreferencesKey("saved_color_themes")
        val AppliedSavedColorThemeId = stringPreferencesKey("applied_saved_color_theme_id")
        val AppLanguage = stringPreferencesKey("app_language")
        val ScheduledDarkModeEnabled = booleanPreferencesKey("scheduled_dark_mode_enabled")
        val ScheduledDarkStartMinute = intPreferencesKey("scheduled_dark_start_minute")
        val ScheduledDarkEndMinute = intPreferencesKey("scheduled_dark_end_minute")
        val LastFmNowPlayingEnabled = booleanPreferencesKey("lastfm_now_playing_enabled")
        val LastFmScrobbleEnabled = booleanPreferencesKey("lastfm_scrobble_enabled")
        val LastFmLoveSyncEnabled = booleanPreferencesKey("lastfm_love_sync_enabled")
        val LastFmEnabled = booleanPreferencesKey("lastfm_enabled")
        val LastFmApiKey = stringPreferencesKey("lastfm_api_key")
        val SetlistFmApiKey = stringPreferencesKey("setlistfm_api_key")
        val LastFmSharedSecret = stringPreferencesKey("lastfm_shared_secret")
        val LastFmUsername = stringPreferencesKey("lastfm_username")
        val LastFmSessionKey = stringPreferencesKey("lastfm_session_key")
        val EchoLinkPcAddress = stringPreferencesKey("echo_link_pc_address")
        val EchoLinkPcToken = stringPreferencesKey("echo_link_pc_token")
        val EchoLinkV2Events = booleanPreferencesKey("echo_link_v2_events")
        val ReplayGainMode = stringPreferencesKey("replay_gain_mode")
        val ReplayGainEnabled = booleanPreferencesKey("replay_gain_enabled")
        val ReplayGainPreampDb = floatPreferencesKey("replay_gain_preamp_db")
        val EchoLinkAutoReconnectEnabled = booleanPreferencesKey("echo_link_auto_reconnect_enabled")
        val EchoLinkPreferLinkedLibrary = booleanPreferencesKey("echo_link_prefer_linked_library")
        val EchoLinkSharePhoneLibraryEnabled = booleanPreferencesKey("echo_link_share_phone_library_enabled")
        val EchoLinkPhonePresenceEnabled = booleanPreferencesKey("echo_link_phone_presence_enabled")
        val LibrarySelectedSource = stringPreferencesKey("library_selected_source")
        val WatchedFolderRescanEnabled = booleanPreferencesKey("watched_folder_rescan_enabled")
        val WatchedLibraryTrees = stringPreferencesKey("watched_library_trees")
        val LastPlaybackSession = stringPreferencesKey("last_playback_session")
        val SubsonicServerUrl = stringPreferencesKey("subsonic_server_url")
        val SubsonicUsername = stringPreferencesKey("subsonic_username")
        val SubsonicPassword = stringPreferencesKey("subsonic_password")
        val WebDavServerUrl = stringPreferencesKey("webdav_server_url")
        val WebDavUsername = stringPreferencesKey("webdav_username")
        val WebDavPassword = stringPreferencesKey("webdav_password")
        val SmbServerUrl = stringPreferencesKey("smb_server_url")
        val SmbUsername = stringPreferencesKey("smb_username")
        val EchoLinkSavedPcs = stringPreferencesKey("echo_link_saved_pcs")
        val JellyfinServerUrl = stringPreferencesKey("jellyfin_server_url")
        val JellyfinUsername = stringPreferencesKey("jellyfin_username")
        val JellyfinPassword = stringPreferencesKey("jellyfin_password")
        val JellyfinUserId = stringPreferencesKey("jellyfin_user_id")
        val ListenBrainzEnabled = booleanPreferencesKey("listenbrainz_enabled")
        val ListenBrainzToken = stringPreferencesKey("listenbrainz_token")
    }
}

private fun normalizeFontFamilyMode(value: String?): String =
    when (value) {
        EchoFontFamilyMode.Outfit,
        EchoFontFamilyMode.Serif,
        EchoFontFamilyMode.Monospace,
        EchoFontFamilyMode.Imported -> value
        else -> EchoFontFamilyMode.System
    }

private fun normalizeLyricsAlignment(value: String?): String =
    when (value) {
        EchoLyricsAlignment.Start,
        EchoLyricsAlignment.Center,
        EchoLyricsAlignment.Dynamic,
        EchoLyricsAlignment.Vertical -> value
        else -> EchoLyricsAlignment.Center
    }

private fun normalizeLyricsMotionMode(value: String?): String =
    when (value) {
        EchoLyricsMotionMode.Calm,
        EchoLyricsMotionMode.Smooth,
        EchoLyricsMotionMode.Stage -> value
        else -> EchoLyricsMotionMode.Smooth
    }

private fun echoLinkSavedPcsFromPreferences(
    raw: String?,
    currentAddress: String?,
    currentSupportsV2: Boolean,
    currentToken: String?,
    secrets: EchoSecretStore,
): List<app.echo.android.model.connect.EchoSavedPcEndpoint> {
    val current = currentAddress?.trim()?.trimEnd('/')?.takeIf { it.isNotBlank() }
    if (!current.isNullOrBlank() && !currentToken.isNullOrBlank()) {
        val perAddressKey = EchoSecretKeys.echoLinkTokenKey(current)
        if (secrets.get(perAddressKey).isNullOrBlank()) {
            secrets.set(perAddressKey, currentToken)
        }
    }
    var saved = EchoSavedPcCodec.decode(raw)
    if (!current.isNullOrBlank()) {
        val existingName = saved.firstOrNull { it.id == current.lowercase() }?.name
        saved = EchoSavedPcCodec.upsert(
            saved,
            app.echo.android.model.connect.EchoSavedPcEndpoint(
                address = current,
                name = existingName ?: current,
                supportsV2Events = currentSupportsV2,
            ),
        )
    }
    return saved.map { endpoint ->
        val token = secrets.get(EchoSecretKeys.echoLinkTokenKey(endpoint.address))
            ?: if (endpoint.id == current?.lowercase()) currentToken else null
        endpoint.copy(token = token)
    }
}

private fun normalizeLibrarySelectedSource(value: String?): String =
    when (value) {
        EchoLibrarySelectedSource.PcEcho,
        EchoLibrarySelectedSource.Cloud -> value
        else -> EchoLibrarySelectedSource.Local
    }

private fun parseEqualizerBandGains(value: String?, presetId: String): List<Float> {
    val parsed = value
        ?.split(',')
        ?.mapNotNull { raw -> raw.trim().toFloatOrNull()?.takeIf(Float::isFinite)?.coerceIn(-60f, 30f) }
        .orEmpty()
    return parsed.ifEmpty { EchoEqualizerPresets.gainsForPreset(presetId) }
}

private fun formatEqualizerBandGains(gainsDb: List<Float>): String =
    gainsDb.joinToString(",") { value ->
        ((value.coerceIn(-60f, 30f) * 10f).toInt() / 10f).toString()
    }

private fun parseChannelBalanceBands(value: String?): List<Float> {
    if (value.isNullOrBlank()) return EchoChannelBalance.zeroBands
    val parsed = value.split(',').mapNotNull { part -> part.toFloatOrNull() }
    return EchoChannelBalance.resizeBands(parsed)
}

private fun formatChannelBalanceBands(gainsDb: List<Float>): String =
    EchoChannelBalance.resizeBands(gainsDb).joinToString(",") { value ->
        ((value * 10f).toInt() / 10f).toString()
    }

internal fun parseEqualizerFilters(value: String?): List<OpraEqBand> {
    if (value.isNullOrBlank()) return emptyList()
    return runCatching {
        val array = JSONArray(value)
        List(array.length()) { index -> array.optJSONObject(index) }
            .mapNotNull { band ->
                val type = band?.optString("type")?.trim()?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val frequency = band.optDouble("frequencyHz", Double.NaN).toFloat()
                if (!frequency.isFinite() || frequency <= 0f) return@mapNotNull null
                OpraEqBand(
                    type = type,
                    frequencyHz = frequency,
                    gainDb = band.optDouble("gainDb", 0.0).toFloat().takeIf { it.isFinite() } ?: 0f,
                    q = band.optDouble("q", Double.NaN).toFloat().takeIf { it.isFinite() },
                    slope = band.optDouble("slope", Double.NaN).toFloat().takeIf { it.isFinite() },
                    enabled = band.optBoolean("enabled", true), scope = app.echo.android.model.playback.EchoEqBandScope.fromId(band.optString("scope")),
                    dynamicMode = app.echo.android.model.playback.EchoEqDynamicMode.fromId(band.optString("dynamicMode")),
                    dynamicThresholdDb = band.optDouble("dynamicThresholdDb", -24.0).toFloat(), dynamicRatio = band.optDouble("dynamicRatio", 2.0).toFloat(),
                    dynamicAttackMs = band.optDouble("dynamicAttackMs", 5.0).toFloat(), dynamicReleaseMs = band.optDouble("dynamicReleaseMs", 80.0).toFloat(),
                )
            }
    }.getOrDefault(emptyList())
}

fun EchoAppSettings.toBackupSettings(): app.echo.android.model.backup.EchoBackupSettings =
    app.echo.android.model.backup.EchoBackupSettings(
        libraryLayout = libraryLayout, homeLayout = homeLayout, playerPageStyle = playerPageStyle, playerTextScale = playerTextScale, playerArtworkScale = playerArtworkScale,
        backgroundMode = customBackgroundMode, backgroundBlur = customBackgroundBlur, backgroundBrightness = customBackgroundBrightness,
        backgroundGlass = customBackgroundGlass, backgroundScale = customBackgroundScale,
        backgroundPositionX = customBackgroundPositionX,
        backgroundPositionY = customBackgroundPositionY,
        themeMode = themeMode,
        colorTheme = colorTheme,
        customAccent = customColors.accent,
        customSecondary = customColors.secondary,
        customBackground = customColors.background,
        savedColorThemes = savedColorThemes,
        appliedSavedColorThemeId = appliedSavedColorThemeId,
        appLanguage = appLanguage,
        performanceMode = performanceMode,
        dynamicColorEnabled = dynamicColorEnabled,
        dynamicArtworkEnabled = dynamicArtworkEnabled,
        compactModeEnabled = compactModeEnabled,
        scheduledDarkModeEnabled = scheduledDarkModeEnabled,
        scheduledDarkStartMinute = scheduledDarkStartMinute,
        scheduledDarkEndMinute = scheduledDarkEndMinute,
        playbackHapticsEnabled = playbackHapticsEnabled,
        pcHandoffEnabled = pcHandoffEnabled,
        showLyricsControlDeck = showLyricsControlDeck,
        onlineLyricsEnabled = onlineLyricsEnabled,
        lockScreenLyricsEnabled = lockScreenLyricsEnabled,
        usbExclusiveEnabled = usbExclusiveEnabled,
        usbBitPerfectEnabled = usbBitPerfectEnabled,
        usbOutputOptions = usbOutputOptions,
        usbExclusiveAutoRequestOnStartup = usbExclusiveAutoRequestOnStartup,
        stopOnTaskRemoved = stopOnTaskRemoved,
        pauseOnAudioDisconnect = pauseOnAudioDisconnect,
        resumeOnAudioReconnect = resumeOnAudioReconnect,
        trackAudioInfoTagsVisible = trackAudioInfoTagsVisible,
        audioFocusEnabled = audioFocusEnabled,
        audioInterruptionPolicy = audioInterruptionPolicy,
        replayGainEnabled = replayGainEnabled,
        replayGainMode = replayGainMode,
        replayGainPreampDb = replayGainPreampDb,
        volume = volume,
        shuffleMode = shuffleOptions.mode.id,
        playNextBehavior = shuffleOptions.playNextBehavior.id,
        shuffleSpreadArtists = shuffleOptions.spreadArtists,
        shuffleRecentTrackCount = shuffleOptions.normalized.recentTrackCount,
        trackTransitions = trackTransitions,
        equalizerEnabled = equalizerEnabled,
        compressorMode = dsp.compressor.id,
        dsp = dsp,
        mseb = mseb,
        msebUserPresets = msebUserPresets,
        equalizerPreset = equalizerPreset,
        equalizerBandGains = equalizerBandGains,
        equalizerPreampDb = equalizerPreampDb,
        equalizerOptions = equalizerOptions,
        headphoneCorrection = headphoneCorrection,
        equalizerParametric = equalizerParametric,
        equalizerSourceLabel = equalizerSourceLabel,
        equalizerFilters = equalizerFilters,
        equalizerUserPresets = equalizerUserPresets,
        equalizerActiveUserPresetId = equalizerActiveUserPresetId,
        equalizerDevicePresetIds = equalizerDevicePresetIds.takeIf { it.isNotEmpty() },
        opraLastQuery = opraLastQuery.takeIf { it.isNotBlank() },
        channelBalance = channelBalance,
        lyricsPageStyle = lyricsPageStyle,
        lyricsFontFamily = lyricsFontFamily,
        lyricsFontScale = lyricsFontScale,
        lyricsTranslationScale = lyricsOptions.translationScale, lyricsRomanizationScale = lyricsOptions.romanizationScale,
        lyricsTranslationCurrentOnly = lyricsOptions.translationCurrentOnly,
        playerOrientationLocked = playerOrientationLocked, pauseOnMute = pauseOnMute,
        lyricsColorMode = lyricsColorMode,
        lyricsAlignment = lyricsAlignment,
        lyricsLineSpacing = lyricsLineSpacing,
        lyricsBackgroundDim = lyricsBackgroundDim,
        lyricsWordHighlightEnabled = lyricsWordHighlightEnabled,
        lyricsEstimatedWordHighlightEnabled = lyricsEstimatedWordHighlightEnabled,
        lyricsWordHighlightIntensity = lyricsWordHighlightIntensity,
        lyricsWordHighlightStyle = lyricsWordHighlightStyle,
        lyricsImmersiveModeEnabled = lyricsImmersiveModeEnabled,
        lyricsMotionMode = lyricsMotionMode,
        lyricsShowTranslation = lyricsShowTranslation,
        lyricsShowRomanization = lyricsShowRomanization,
        lyricsFocusGlowEnabled = lyricsFocusGlowEnabled,
        uiFontFamily = uiFontFamily,
        uiFontScale = uiFontScale,
        uiDensityScale = uiDensityScale,
    )

internal fun formatEqualizerFilters(filters: List<OpraEqBand>): String {
    val array = JSONArray()
    filters.forEach { band ->
        array.put(
            JSONObject().apply {
                put("type", band.type)
                put("frequencyHz", band.frequencyHz.toDouble())
                put("gainDb", band.gainDb.toDouble())
                put("enabled", band.enabled); put("scope", band.scope.id); put("dynamicMode", band.dynamicMode.id)
                put("dynamicThresholdDb", band.dynamicThresholdDb); put("dynamicRatio", band.dynamicRatio)
                put("dynamicAttackMs", band.dynamicAttackMs); put("dynamicReleaseMs", band.dynamicReleaseMs)
                band.q?.let { put("q", it.toDouble()) }
                band.slope?.let { put("slope", it.toDouble()) }
            },
        )
    }
    return array.toString()
}

internal fun EchoSavedPlaybackSession.toPreferenceValue(): String =
    JSONObject().apply {
        put("currentIndex", currentIndex)
        put("positionMs", positionMs.coerceAtLeast(0L))
        put("playWhenReady", playWhenReady)
        put("shuffleEnabled", shuffleEnabled)
        put("repeatMode", repeatMode.toPreferenceValue())
        put("playbackSpeed", playbackSpeed.toDouble())
        put("playbackPitch", playbackPitch.toDouble())
        put("shuffleOrder", JSONArray(shuffleOrder))
        put(
            "queue",
            JSONArray().apply {
                queue.forEach { track ->
                    put(
                        JSONObject().apply {
                            track.queueContext?.let { context ->
                                put("queueEntry", context.entryId)
                                put("nextUp", context.nextUp)
                                put("queueSource", context.source)
                                if (context.automaticShuffle) put("automaticShuffle", true)
                                put("shuffleGroup", context.shuffleGroup)
                            }
                            put("id", track.id)
                            put("uri", track.uri)
                            put("title", track.title)
                            put("artist", track.artist)
                            put("album", track.album)
                            put("artworkUri", track.artworkUri)
                            put("durationMs", track.durationMs.coerceAtLeast(0L))
                            put("clipStartMs", track.clipStartMs.coerceAtLeast(0L))
                            put("clipEndMs", track.clipEndMs.coerceAtLeast(0L))
                            track.sampleRateHz?.takeIf { it > 0 }?.let { put("sampleRateHz", it) }
                            track.trackNumber?.takeIf { it > 0 }?.let { put("trackNumber", it) }
                            track.discNumber?.takeIf { it > 0 }?.let { put("discNumber", it) }
                            track.albumArtist?.let { put("albumArtist", it) }
                            track.sourceId?.takeIf { it.isNotBlank() }?.let { put("sourceId", it) }
                        },
                    )
                }
            },
        )
    }.toString()

internal data class EchoSavedPlaybackResume(
    val queueIdentity: String,
    val currentIndex: Int,
    val positionMs: Long,
    val playWhenReady: Boolean,
    val shuffleEnabled: Boolean,
    val repeatMode: EchoRepeatMode,
    val playbackSpeed: Float,
    val playbackPitch: Float,
    val shuffleResume: app.echo.android.model.playback.PlaybackShuffleResume? = null,
)

internal fun EchoSavedPlaybackSession.playbackQueueIdentity(): String {
    val digest = MessageDigest.getInstance("SHA-256")
    digest.update(shuffleOrder.joinToString(",").toByteArray(StandardCharsets.UTF_8))
    queue.forEach { track ->
        listOf(
            track.queueContext?.let { context ->
                // Old resume records hashed this three-field representation.
                val base = "PlaybackQueueContext(entryId=${context.entryId}, nextUp=${context.nextUp}, source=${context.source})"
                if (context.automaticShuffle || context.shuffleGroup != null) {
                    "$base automaticShuffle=${context.automaticShuffle} shuffleGroup=${context.shuffleGroup}"
                } else base
            }.orEmpty(),
            track.id,
            track.uri,
            track.title,
            track.artist,
            track.album.orEmpty(),
            track.artworkUri.orEmpty(),
            track.durationMs.toString(),
            (track.sampleRateHz?.takeIf { it > 0 } ?: 0).toString(),
        ).forEach { value ->
            digest.update(value.toByteArray(StandardCharsets.UTF_8))
            digest.update(0.toByte())
        }
        // Keep legacy identities for whole files; changed CUE bounds must rewrite the queue.
        if (track.clipStartMs > 0L || track.clipEndMs > 0L) {
            listOf("clip", track.clipStartMs.toString(), track.clipEndMs.toString()).forEach { value ->
                digest.update(value.toByteArray(StandardCharsets.UTF_8))
                digest.update(0.toByte())
            }
        }
    }
    return digest.digest().joinToString(separator = "") { byte ->
        (byte.toInt() and 0xFF).toString(16).padStart(2, '0')
    }
}

internal fun EchoSavedPlaybackSession.toResumePreferenceValue(queueIdentity: String): String =
    JSONObject().apply {
        put("queueIdentity", queueIdentity)
        put("currentIndex", currentIndex)
        put("positionMs", positionMs.coerceAtLeast(0L))
        put("playWhenReady", playWhenReady)
        put("shuffleEnabled", shuffleEnabled)
        put("repeatMode", repeatMode.toPreferenceValue())
        put("playbackSpeed", playbackSpeed.toDouble())
        put("playbackPitch", playbackPitch.toDouble())
        shuffleResume?.let { state ->
            put("shuffleResume", JSONObject().apply {
                put("entryId", state.entryId)
                state.pureRemaining?.let { put("remaining", it) }
                put("recent", JSONArray(state.recentTrackIds))
                put("previous", JSONArray(state.previousEntryIds))
            })
        }
    }.toString()

internal fun parsePlaybackResume(raw: String): EchoSavedPlaybackResume? =
    runCatching {
        val json = JSONObject(raw)
        val queueIdentity = json.optString("queueIdentity").takeIf { it.isNotBlank() }
            ?: return@runCatching null
        EchoSavedPlaybackResume(
            queueIdentity = queueIdentity,
            currentIndex = json.optInt("currentIndex", -1),
            positionMs = json.optLong("positionMs").coerceAtLeast(0L),
            playWhenReady = json.optBoolean("playWhenReady", false),
            shuffleEnabled = json.optBoolean("shuffleEnabled", false),
            repeatMode = parseSavedRepeatMode(json.optString("repeatMode")),
            playbackSpeed = json.optDouble("playbackSpeed", 1.0).toFloat().coerceIn(0.5f, 2.0f),
            playbackPitch = json.optDouble("playbackPitch", 1.0).toFloat().coerceIn(0.5f, 2.0f),
            shuffleResume = json.optJSONObject("shuffleResume")?.let(::parseShuffleResume),
        )
    }.getOrNull()

private fun parseShuffleResume(json: JSONObject): app.echo.android.model.playback.PlaybackShuffleResume? {
    val entryId = json.optString("entryId").takeIf { it.isNotBlank() } ?: return null
    fun ids(key: String): List<String> {
        val array = json.optJSONArray(key) ?: return emptyList()
        val from = (array.length() - app.echo.android.model.playback.PlaybackShuffleResume.HistoryLimit).coerceAtLeast(0)
        return (from until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotBlank) }
    }
    return app.echo.android.model.playback.PlaybackShuffleResume(entryId,
        json.optInt("remaining", -1).takeIf { it >= 0 }, ids("recent"), ids("previous"))
}

internal fun EchoSavedPlaybackSession.withPlaybackResume(
    resume: EchoSavedPlaybackResume?,
): EchoSavedPlaybackSession {
    if (resume == null || resume.queueIdentity != playbackQueueIdentity()) return this
    if (resume.currentIndex !in queue.indices) return this
    return copy(
        currentIndex = resume.currentIndex,
        positionMs = resume.positionMs,
        playWhenReady = resume.playWhenReady,
        shuffleEnabled = resume.shuffleEnabled,
        repeatMode = resume.repeatMode,
        playbackSpeed = resume.playbackSpeed,
        playbackPitch = resume.playbackPitch,
        shuffleResume = resume.shuffleResume?.takeIf { it.entryId == queue[resume.currentIndex].queueContext?.entryId },
    )
}

internal fun parsePlaybackSession(raw: String): EchoSavedPlaybackSession? =
    runCatching {
        val json = JSONObject(raw)
        val queueJson = json.optJSONArray("queue") ?: return@runCatching null
        val queue = buildList {
            for (index in 0 until queueJson.length()) {
                val item = queueJson.optJSONObject(index) ?: continue
                val id = item.optString("id").takeIf { it.isNotBlank() } ?: continue
                val uri = item.optString("uri").takeIf { it.isNotBlank() } ?: continue
                add(
                    EchoTrackRef(
                        queueContext = item.optString("queueEntry").takeIf { it.isNotBlank() }?.let {
                            app.echo.android.model.playback.PlaybackQueueContext(
                                it, item.optBoolean("nextUp"), item.optString("queueSource").takeIf { value -> value.isNotBlank() && value != "null" },
                                automaticShuffle = item.optBoolean("automaticShuffle"),
                                shuffleGroup = item.optString("shuffleGroup").takeIf { value -> value.isNotBlank() && value != "null" },
                            )
                        },
                        id = id,
                        uri = uri,
                        title = item.optString("title").ifBlank { "Unknown Track" },
                        artist = item.optString("artist").ifBlank { "Unknown Artist" },
                        album = item.optString("album").takeIf { it.isNotBlank() },
                        artworkUri = item.optString("artworkUri").takeIf { it.isNotBlank() },
                        durationMs = item.optLong("durationMs").coerceAtLeast(0L),
                        sampleRateHz = item.optInt("sampleRateHz").takeIf { it > 0 },
                        trackNumber = item.optInt("trackNumber").takeIf { it > 0 },
                        discNumber = item.optInt("discNumber").takeIf { it > 0 },
                        albumArtist = item.optString("albumArtist").takeIf { it.isNotBlank() && it != "null" },
                        sourceId = item.optString("sourceId").takeIf { it.isNotBlank() },
                        clipStartMs = item.optLong("clipStartMs").coerceAtLeast(0L),
                        clipEndMs = item.optLong("clipEndMs").coerceAtLeast(0L),
                    ),
                )
            }
        }
        val currentIndex = json.optInt("currentIndex", -1)
        if (queue.isEmpty() || currentIndex !in queue.indices) return@runCatching null
        EchoSavedPlaybackSession(
            queue = queue,
            shuffleOrder = json.optJSONArray("shuffleOrder")?.let { order ->
                (0 until order.length()).map { order.optInt(it, -1) }.takeIf { values ->
                    values.size == queue.size && values.toSet().size == queue.size && values.all { it in queue.indices }
                }
            }.orEmpty(),
            currentIndex = currentIndex,
            positionMs = json.optLong("positionMs").coerceAtLeast(0L),
            playWhenReady = json.optBoolean("playWhenReady", false),
            shuffleEnabled = json.optBoolean("shuffleEnabled", false),
            repeatMode = parseSavedRepeatMode(json.optString("repeatMode")),
            playbackSpeed = json.optDouble("playbackSpeed", 1.0).toFloat().coerceIn(0.5f, 2.0f),
            playbackPitch = json.optDouble("playbackPitch", 1.0).toFloat().coerceIn(0.5f, 2.0f),
        )
    }.getOrNull()

internal fun EchoRepeatMode.toPreferenceValue(): String = when (this) {
    EchoRepeatMode.All -> "all"
    EchoRepeatMode.One -> "one"
    EchoRepeatMode.Off -> "off"
}

internal fun parseSavedRepeatMode(raw: String?): EchoRepeatMode = when (raw?.lowercase()) {
    "all" -> EchoRepeatMode.All
    "one" -> EchoRepeatMode.One
    else -> EchoRepeatMode.Off
}
