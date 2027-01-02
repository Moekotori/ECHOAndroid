import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../design/colors.dart';
import '../design/cover_art.dart';
import 'launch_intro.dart';
import '../design/motion.dart';
import '../design/theme.dart';
import '../design/theme_presets.dart';
import '../features/library/library_overview_source.dart';
import '../features/library/ios_library_model.dart';
import '../features/library/ios_open_audio.dart';
import '../features/broadcast/recommended_stations.dart';
import '../features/broadcast/station_artwork.dart';
import '../features/backdrop/app_background.dart';
import '../features/backdrop/background_files.dart';
import '../features/connect/connected_device.dart';
import '../features/connect/link_phone_presence.dart';
import '../features/connect/hub/link_hub_page.dart';
import '../features/connect/hub/cast_outputs.dart';
import '../features/connect/hub/device_link_directory.dart';
import '../features/connect/hub/link_directory.dart';
import '../features/connect/hub/link_hub_services.dart';
import '../features/connect/remote_controller.dart';
import '../features/connect/pc_lyrics.dart';
import '../features/connect/playback_continuation.dart';
import '../features/connect/pc_catalog_playback.dart';
import '../features/connect/saved_link_devices.dart';
import '../features/headphone/headphone_catalog_scope.dart';
import '../features/home/home_feed.dart';
import '../features/navidrome/navidrome_lyrics.dart';
import '../features/onboarding/onboarding_page.dart';
import '../features/onboarding/onboarding_replay.dart';
import '../features/player/player_controller.dart';
import '../features/settings/playback_dsp_binding.dart';
import '../features/headphone/ios_autoeq_catalog.dart';
import '../features/settings/android_audio_binding.dart';
import '../features/settings/settings_controller.dart';
import '../features/settings/output_sound_profiles.dart';
import '../features/settings/app_update_host.dart';
import '../features/settings/settings_store.dart';
import '../features/plugins/plugin_appearance.dart';
import '../features/plugins/plugin_controller.dart';
import '../features/plugins/plugins_page.dart';
import '../features/player/player_options.dart';
import '../features/player/usb_volume_hud.dart';
import '../l10n/localization.dart';
import '../preview/sample_background.dart';
import '../preview/sample_cast_targets.dart';
import '../preview/sample_history.dart';
import '../preview/sample_headphone_catalog.dart';
import '../preview/sample_broadcast_library.dart';
import '../preview/sample_hub.dart';
import '../preview/sample_cloud_library.dart';
import '../preview/sample_navidrome.dart';
import '../preview/sample_library.dart';
import '../preview/sample_library_overview.dart';
import '../preview/sample_link_directory.dart';
import '../preview/sample_pc_dsp.dart';
import '../features/lyrics/device_lyrics.dart';
import '../features/lyrics/automatic_lyrics.dart';
import '../features/library/library_care.dart';
import '../features/library/playlist_subscription_sync.dart';
import '../features/library/subscription_feeds.dart';
import '../features/lyrics/ios_local_lyrics.dart';
import '../features/lyrics/formats/lyrics_parser.dart';
import '../features/lyrics/track_network_lyrics.dart';
import '../features/lyrics/lyric_line.dart';
import '../features/lyrics/lyrics_font.dart';
import '../features/library/track.dart';
import '../features/library/nfc_music_host.dart';
import '../preview/pc_preview_songs.dart';
import '../preview/sample_lyrics.dart';
import '../preview/sample_remote.dart';
import '../preview/sample_tags.dart';
import '../features/tag_editor/tag_editor_host.dart';
import '../features/tag_editor/device_tag_editing.dart';
import 'app_shell.dart';
import 'home_widget_sync.dart';
import 'keyboard_dismiss.dart';
import 'playback_lyrics_sync.dart';
import '../design/page_memory.dart';
import 'tab_navigator.dart';
import 'theme_clock.dart';
import '../design/echo_dialog.dart';
import '../design/toast.dart';

/// 外观：`--dart-define=ECHO_THEME=dark|light`，默认跟随系统。
const _themeSetting = String.fromEnvironment('ECHO_THEME');

class EchoApp extends StatefulWidget {
  const EchoApp({
    super.key,
    this.preview = const bool.fromEnvironment('ECHO_PREVIEW'),
    this.settings,
    this.pluginStore,
    this.pageMemory,
    this.backgroundFiles,
    this.launchIntro = false,
    this.legacyScanDuration,
    this.playback,
  });

  final bool preview;

  /// 冷启动开场（[LaunchIntro]）。正式入口打开；样例模式在 `ECHO_PAGE=launch` 时出现。
  final bool launchIntro;
  final int? legacyScanDuration;
  final LocalPlayback? playback;

  /// 启动时从存档读出的设置；不传时只在内存里保存（测试、预览）。
  final SettingsController? settings;
  final SettingsStore? pluginStore;
  final PageMemory? pageMemory;

  /// 自定义背景图的存放处；不传时只在内存里（测试、预览）。
  final BackgroundFiles? backgroundFiles;

  @override
  State<EchoApp> createState() => _EchoAppState();
}

class _EchoAppState extends State<EchoApp> with WidgetsBindingObserver {
  bool get _iosRemote =>
      !widget.preview && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _nativeLink => !widget.preview && EchoLinkPlatform.supported;
  AppPermissions? get _linkPermissions =>
      _nativeLink && defaultTargetPlatform == TargetPlatform.android
      ? const AppPermissions()
      : null;
  late final _remote = RemoteController(
    pcOutputOnly: _iosRemote && _playback == null,
    defaultPhonePresence: !_iosRemote,
  );
  final _navigator = GlobalKey<NavigatorState>();
  final _linkOpen = ValueNotifier<int>(0);
  late final _settings = widget.settings ?? SettingsController();
  late final _pageMemory = widget.pageMemory ?? PageMemory();
  late final _savedLinkDevices = SavedLinkDevices(_settings);
  late final _background = AppBackground(
    settings: _settings,
    files: widget.backgroundFiles ?? MemoryBackgroundFiles(),
    pick: widget.preview || kIsWeb
        ? pickSampleBackground
        : defaultTargetPlatform == TargetPlatform.android || _iosRemote
        ? const LocalLibraryFiles().pickBackgroundImage
        : null,
  );
  StreamSubscription<String>? _pairingLinks;
  StreamSubscription<({String id, int count})>? _incomingAudio;
  StreamSubscription<LocalScanSnapshot>? _coverScans;
  CompanionSession? _rememberedSession;
  bool _pairingPrompt = false;
  late AppLook _look = _settings.look;

  /// 首次进入的引导盖在应用外壳上；样例模式只在 `ECHO_PAGE=onboarding` 时出现。
  late bool _onboarding = widget.preview
      ? const String.fromEnvironment('ECHO_PAGE') == 'onboarding'
      : !_settings.flag('onboarded');
  bool _onboardingLeaving = false;
  late final _themeClock = ThemeClock(_settings);
  bool _autoScanInForeground = false;
  bool? _autoScanActive;
  late bool _scanDurationReady = widget.legacyScanDuration == null;
  late final _deviceLibrary = widget.preview ? null : LocalMusicLibrary.device;
  late final _library = _deviceLibrary == null && !_iosRemote
      ? SampleLibrary()
      : null;
  late final LibraryOverviewSource? _libraryOverview = switch (_deviceLibrary) {
    final library? => DeviceLibraryOverview(library),
    null => switch (_library) {
      final sample? => SampleLibraryOverview(sample),
      null => null,
    },
  };
  StreamSubscription<String>? _careWrites;
  AutomaticLyrics? _autoLyrics;
  PlaylistSubscriptionSync? _subscriptions;
  late final _deviceLyrics = _deviceLibrary == null
      ? null
      : DeviceLyrics(
          _deviceLibrary,
          priority: () => _settings.text('lyricsPriority'),
          onlineEnabled: () => _settings.flag('onlineLyrics'),
          readOnline: const LocalLibraryFiles().onlineLyrics,
          readCachedOnline: (id) =>
              const LocalLibraryFiles().onlineLyrics(id, allowNetwork: false),
          readSelection: const LocalLibraryFiles().lyricsSelection,
          readPersonalOffset: const EchoLocalSync().lyricsOffset,
          readCalibration: const LocalLibraryFiles().lyricsCalibration,
        );
  late final _trackNetworkLyrics = TrackNetworkLyrics(
    android: defaultTargetPlatform == TargetPlatform.android,
  );
  late final _playback = widget.preview
      ? null
      : widget.playback ?? LocalPlayback.device;
  late final _iosLibrary = _iosRemote && _playback != null
      ? IosLibraryModel(const IosAudioFiles())
      : null;
  late final _usbVolumeKeys =
      !widget.preview &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android
      ? const UsbVolumeKeys().events
      : null;
  late final _iosSharing = IosPhoneLibraryHost(
    lyricsForTrack: (id) async {
      try {
        final documents = IosLocalLyrics(
          await const IosAudioFiles().lyricsDocuments(id),
        );
        final chosen = documents.selected;
        return iosSharedLyrics(
          documents.adjusted(
            chosen.isNotEmpty
                ? chosen
                : documents.local(
                    sidecarFirst:
                        _settings.text('lyricsPriority') == '同名 .lrc 文件',
                  ),
          ),
        );
      } on Exception {
        return null;
      }
    },
  );
  late final _headphones = widget.preview
      ? SampleHeadphoneCatalog()
      : _iosRemote
      ? const IosAutoEqCatalog()
      : HeadphoneCatalog.device;
  late final _player = _makePlayer();
  late final _phonePresence = LinkPhonePresence(_remote, _player);
  late final _plugins = PluginController(
    player: _player,
    runtime: widget.preview ? null : PluginRuntime.device,
    store: widget.pluginStore,
    deviceHome: _deviceLibrary != null || _iosLibrary != null,
  );

  ThemeData _lightTheme = echoTheme(Brightness.light);
  ThemeData _darkTheme = echoTheme(Brightness.dark);
  Map<String, Color>? _lightPalette, _darkPalette;
  String _themePreset = '';

  /// 主题预设给出底色板，插件配色再盖在上面；两者都没有时用 ECHO 默认色板。
  void _syncTheme() {
    final active = _plugins.activeAppearance(AppearanceKind.theme);
    Map<String, Color>? light, dark;
    if (active != null) {
      final values = _plugins.values(active.plugin);
      light = active.appearance.palette(Brightness.light, values);
      dark = active.appearance.palette(Brightness.dark, values);
    }
    final presetId = _settings.text(ThemePreset.key);
    if (presetId == _themePreset &&
        mapEquals(light, _lightPalette) &&
        mapEquals(dark, _darkPalette)) {
      return;
    }
    final preset = ThemePreset.byId(presetId);
    EchoColors base(Brightness b) =>
        preset?.colors(b) ??
        (b == Brightness.dark ? EchoColors.dark : EchoColors.light);
    final lightBase = base(Brightness.light);
    final darkBase = base(Brightness.dark);
    setState(() {
      _themePreset = presetId;
      _lightPalette = light;
      _darkPalette = dark;
      _lightTheme = echoTheme(
        Brightness.light,
        palette: light == null
            ? lightBase
            : applyPluginPalette(lightBase, light),
      );
      _darkTheme = echoTheme(
        Brightness.dark,
        palette: dark == null ? darkBase : applyPluginPalette(darkBase, dark),
      );
    });
  }

  Future<void> _startPlugins() async {
    await _plugins.start();
    if (!mounted) return;
    if (widget.preview && const bool.fromEnvironment('ECHO_PLUGIN_SAMPLE')) {
      await _plugins.installExample();
      for (final plugin in _plugins.plugins) {
        for (final permission in plugin.requested) {
          await _plugins.grant(plugin.id, permission, true);
        }
        await _plugins.enable(plugin.id, true);
      }
    }
  }

  PlaybackDspBinding? _dsp;
  HomeWidgetSync? _homeWidgets;
  PlaybackLyricsSync? _playbackLyrics;
  String? _currentSoundRoute;
  AndroidAudioBinding? _androidAudio;
  bool? _requestedMixWithOtherApps;
  bool? _requestedUsbAutoRequest;
  ({bool pause, bool resume})? _requestedAudioRoute;
  LocalDsdMode? _requestedDsdMode;
  ({
    LocalPcmUpsamplingMode mode,
    LocalPcmVoicing voicing,
    LocalPcmReconstruction reconstruction,
  })?
  _requestedPcmUpsampling;
  ({bool smart, bool fade, int fadeMs, bool playPauseFade, bool keepOutro})?
  _requestedTrackTransitions;
  ({LocalShuffleRule rule, int recentCount})? _requestedShuffleRule;
  late final _hub = widget.preview ? sampleHub() : null;

  /// 互联页的电台与播客：样例模式接样例目录。
  late final BroadcastLibrary? _hubBroadcasts = widget.preview
      ? SampleBroadcastLibrary()
      : BroadcastLibrary.device;
  late final _cloud = widget.preview
      ? SampleCloudLibrary()
      : CloudLibrary.device;
  late final _navidrome = switch (_cloud) {
    final SampleCloudLibrary cloud => SampleNavidrome(cloud),
    _ => NavidromeLibrary.device,
  };

  late final _sampleLinkDirectory = widget.preview
      ? SampleLinkDirectory()
      : null;

  /// 互联中心的设备目录：正式版由系统发现、已保存设备和当前会话合成。
  /// 局域网发现只在互联页或侧边菜单可见时进行；上次的电脑在启动时直接续连。
  LinkDirectory? _directory;
  LinkDirectory get _linkDirectory => _directory ??=
      _sampleLinkDirectory ??
      DeviceLinkDirectory(
        remote: _remote,
        session: _session,
        permissions: _linkPermissions,
        onNetworkGranted: () => _cast?.onNetworkGranted(),
        saved: _nativeLink ? _savedLinkDevices : null,
        discover: _nativeLink ? () => EchoLinkPlatform.devices : null,
      );

  /// DLNA / Chromecast 输出，只在 Android 原生播放器上可用。
  CastOutputs? _cast;
  CastOutputs? get _castOutputs {
    if (_cast != null || widget.preview || !_player.isNative) return _cast;
    final cast = LanCast.device;
    return cast == null
        ? null
        : _cast = CastOutputs(
            cast,
            player: _player,
            onStarted: () => _remote.setRemoteMode(false),
          );
  }

  PlayerController _makePlayer() {
    void selectPhone() => _remote.setRemoteMode(false);
    final library = _library;
    if (library == null) {
      final player = PlayerController(
        playback: _playback,
        onLocalPlay: selectPhone,
        outputSelection: () => _remote.outputSelection,
        onExclusiveChanged: (enabled) => _settings.set('usbExclusive', enabled),
      );
      // 启动时恢复上次在听的电台（内置或我的电台），迷你条和播放页也显示电台图。
      for (final station in [...guangzhouStations, ...recommendedStations]) {
        player.expectBroadcast(stationTrack(station));
      }
      unawaited(
        BroadcastLibrary.device
            ?.stations()
            .then((saved) {
              for (final station in saved) {
                player.expectBroadcast(stationTrack(station));
              }
            })
            .catchError((Object _) {}),
      );
      return player;
    }
    final real = PcPreviewSongs.songs.firstOrNull;
    return PlayerController(
      output: 'USB DAC',
      sampleLibrary: library.local,
      onLocalPlay: selectPhone,
    )..play(
      real?.track ?? library.track('l8'),
      queue: library.local,
      from: real == null
          ? const Duration(minutes: 2, seconds: 22)
          : PcPreviewSongs.startAt(real),
    );
  }

  Future<Uri?> _renewLinkStream(String sourceKey, String trackId) async {
    var session = _remote.companion;
    if (session == null) {
      final saved = _savedLinkDevices.reconnectTarget;
      if (saved == null) return null;
      final savedId = saved.deviceId;
      final savedSource = savedId?.isNotEmpty == true
          ? 'device:$savedId'
          : 'origin:${saved.origin}';
      if (savedSource != sourceKey) return null;
      if (_linkPermissions case final access?) {
        if (!await access.hasLocalNetworkAccess(origin: saved.origin) ||
            !mounted ||
            _remote.hasSession) {
          return null;
        }
      }
      session = _session(saved.target);
      _remote.open(session, sample: false);
    }
    final device = await session.connect();
    if (!identical(session, _remote.companion) ||
        sourceKey != linkPlaybackSourceKey(session, device)) {
      return null;
    }
    final result = await (device.canControlPlayback
        ? session.catalog.phoneStream(
            trackId,
            sourceRange: true,
            acceptDsd: LocalPlayback.supportsDsd,
            acceptTta: LocalPlayback.supportsTta,
          )
        : session.catalog.stream(
            trackId,
            sourceRange: true,
            acceptDsd: LocalPlayback.supportsDsd,
          ));
    return identical(session, _remote.companion) ? result.url : null;
  }

  @override
  void initState() {
    super.initState();
    if (_nativeLink && _playback != null) _phonePresence.start();
    if (_iosLibrary case final ios?) {
      _incomingAudio = ios.files.incomingDocuments.listen(
        (batch) => unawaited(confirmIosAudio(_navigator, ios, _player, batch)),
        onError: (Object _) {},
      );
    }
    if (_nativeLink) _remote.addListener(_rememberLinkSession);
    _remote.addListener(_syncCastOutput);
    if (_deviceLibrary case final library?) {
      // Settings and folder management can also scan before the songs tab opens.
      _coverScans = library.scanProgress.listen(
        CoverImage.retryAfterScan,
        onError: (Object _) {},
      );
    }
    if (_deviceLibrary != null || (_iosRemote && _playback != null)) {
      _pairingLinks = EchoLinkPlatform.pairingLinks.listen(
        (address) => unawaited(_confirmPairingLink(address)),
        onError: (Object _) {},
      );
    }
    if (_playback != null) {
      const LocalLinkStreams().bind(
        _renewLinkStream,
        loadPage: (cursor) async {
          final session = _remote.companion;
          if (session == null) {
            throw const LinkException('Playback source disconnected');
          }
          if (cursor['kind'] == 'handoff') {
            return loadHandoffPage(
              session,
              cursor,
              () => mounted && identical(session, _remote.companion),
              onPartial: () {
                final context = _navigator.currentContext;
                if (context != null && context.mounted) {
                  showEchoToast(context, context.l10n.linkQueuePartial);
                }
              },
            );
          }
          return PcCatalogPlayback.load(
            session,
            cursor,
            () => mounted && identical(session, _remote.companion),
            _player,
          );
        },
      );
    }
    WidgetsBinding.instance.addObserver(this);
    _plugins.addListener(_syncTheme);
    _settings.addListener(_syncTheme);
    _syncTheme();
    _autoScanInForeground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _settings.addListener(_syncAutoScan);
    _syncAutoScan();
    if (widget.legacyScanDuration case final duration?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_migrateScanDuration(duration));
      });
    }
    unawaited(_startPlugins());
    _settings.addListener(_syncShuffleRule);
    _syncShuffleRule();
    if (_playback case final playback?) {
      _player.addListener(_syncSoundProfile);
      _syncSoundProfile();
      final headphones = _headphones;
      _dsp = PlaybackDspBinding(
        _settings,
        playback,
        resolveHeadphone: headphones is IosAutoEqCatalog
            ? headphones.configuration
            : null,
      );
    }
    if (_playback != null) {
      _settings.addListener(_syncAudioMixing);
      _settings.addListener(_syncAudioRoute);
      _syncAudioMixing();
      _syncAudioRoute();
      unawaited(
        loadLyricsFont().then((family) {
          if (mounted &&
              family != null &&
              _settings.importedLyricsFont == null) {
            _settings.setImportedLyricsFont(family);
          }
        }),
      );
    }
    if (_playback != null && !_iosRemote) {
      if (!widget.preview && AppUpdates.isAndroid) {
        _androidAudio = AndroidAudioBinding(_settings);
      }
      _settings.addListener(_syncUsbAutoRequest);
      _settings.addListener(_syncDsdMode);
      _settings.addListener(_syncPcmUpsampling);
      _settings.addListener(_syncTrackTransitions);
      _syncUsbAutoRequest();
      _syncDsdMode();
      _syncPcmUpsampling();
      _syncTrackTransitions();
      if (_deviceLibrary != null &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android) {
        _subscriptions = PlaylistSubscriptionSync(
          SubscriptionFeeds(_remote, _plugins),
        )..start(_autoScanInForeground);
        _careWrites = LibraryCare.writes.stream.listen((id) {
          _deviceLyrics?.invalidate(id);
          _player.refreshLyrics(id);
        });
        _autoLyrics = AutomaticLyrics(
          _player,
          _settings,
          _deviceLibrary,
          _originalLyricsFor,
        )..start();
      }
      _playbackLyrics = PlaybackLyricsSync(_player, _settings, _lyricsFor)
        ..start(background: !_autoScanInForeground);
      if (HomeScreenWidgets.supported) {
        _homeWidgets = HomeWidgetSync(
          player: _player,
          settings: _settings,
          remote: _remote,
          lyrics: _lyricsFor,
          remoteLyrics: (trackId) async {
            final session = _remote.companion;
            final media = _remote.playingMedia;
            if (media != null && media.canReadLyrics && media.paired) {
              return pcLyricsFromResponse(await media.lyrics());
            }
            return session == null ? [] : await loadPcLyrics(session, trackId);
          },
        )..start();
      }
    }
    // 样例模式：互联中心发现并连上的设备就是全应用的遥控会话，首页和曲库随之显示。
    _sampleLinkDirectory?.addListener(_syncLinkSession);
    // 只有应用级外观和语言设置会重建应用外壳。
    _settings.addListener(_syncLook);
    _themeClock.addListener(_syncThemeMode);
    if (_autoScanInForeground) _restoreLink();
  }

  /// 重启后不用再手动连接：按保存的地址和凭据续连上次的电脑。
  /// 进程在后台被拉起时等到回到前台再连。
  void _restoreLink() {
    if (!_nativeLink) return;
    if (_linkDirectory case final DeviceLinkDirectory directory) {
      directory.restore();
    }
  }

  void _syncThemeMode() => setState(() {});

  Future<void> _migrateScanDuration(int duration) async {
    try {
      await const LocalImportSettings().migrateDuration(duration);
    } on PlatformException {
      // Retry on the next launch.
    }
    if (!mounted) return;
    _scanDurationReady = true;
    _syncAutoScan();
  }

  void _syncAutoScan() {
    if (_deviceLibrary == null || !_scanDurationReady) return;
    final active = _autoScanInForeground && _settings.flag('watchFolders');
    if (_autoScanActive == active) return;
    _autoScanActive = active;
    unawaited(
      const LocalLibraryWatch().setActive(active).onError<Exception>((_, _) {
        if (_autoScanActive == active) _autoScanActive = null;
      }),
    );
  }

  void _syncLook() {
    final look = _settings.look;
    if (look != _look) setState(() => _look = look);
  }

  void _syncAudioMixing() {
    final playback = _playback;
    if (playback == null || _settings.awaitsLegacyValue('mixWithOtherApps')) {
      return;
    }
    final enabled = _settings.flag('mixWithOtherApps');
    if (_requestedMixWithOtherApps == enabled) return;
    _requestedMixWithOtherApps = enabled;
    unawaited(
      playback.setMixWithOtherApps(enabled).onError<Exception>((error, _) {
        if (_requestedMixWithOtherApps == enabled) {
          _requestedMixWithOtherApps = null;
        }
        debugPrint('与其他应用同时播放设置同步失败：$error');
      }),
    );
  }

  void _syncAudioRoute() {
    final playback = _playback;
    if (playback == null) return;
    final options = (
      pause: _settings.flag('pauseOnUnplug'),
      resume: _settings.flag('resumeOnReconnect'),
    );
    if (_requestedAudioRoute == options) return;
    _requestedAudioRoute = options;
    unawaited(
      playback
          .setAudioRoutePolicy(
            pauseOnDisconnect: options.pause,
            resumeOnReconnect: options.resume,
          )
          .onError<Exception>((error, _) {
            if (_requestedAudioRoute == options) _requestedAudioRoute = null;
            debugPrint('耳机拔插设置同步失败：$error');
          }),
    );
  }

  void _syncUsbAutoRequest() {
    final playback = _playback;
    if (playback == null) return;
    final enabled = _settings.flag('usbAuto');
    if (_requestedUsbAutoRequest == enabled) return;
    _requestedUsbAutoRequest = enabled;
    unawaited(
      playback.setUsbAutoRequest(enabled).onError<Exception>((error, _) {
        if (_requestedUsbAutoRequest == enabled) {
          _requestedUsbAutoRequest = null;
        }
        debugPrint('启动时请求独占设置同步失败：$error');
      }),
    );
  }

  void _syncDsdMode() {
    final playback = _playback;
    if (playback == null) return;
    final mode = _settings.dsdMode;
    if (_requestedDsdMode == mode) return;
    _requestedDsdMode = mode;
    unawaited(
      playback.setDsdMode(mode).onError<Exception>((error, _) {
        if (_requestedDsdMode == mode) _requestedDsdMode = null;
        debugPrint('DSD 输出设置同步失败：$error');
      }),
    );
  }

  void _syncPcmUpsampling() {
    final playback = _playback;
    if (playback == null) return;
    final options = (
      mode: _settings.pcmUpsampling,
      voicing: _settings.pcmVoicing,
      reconstruction: _settings.pcmReconstruction,
    );
    if (_requestedPcmUpsampling == options) return;
    _requestedPcmUpsampling = options;
    unawaited(
      playback
          .setPcmUpsampling(
            options.mode,
            voicing: options.voicing,
            reconstruction: options.reconstruction,
          )
          .onError<Exception>((error, _) {
            if (_requestedPcmUpsampling == options) {
              _requestedPcmUpsampling = null;
            }
            debugPrint('PCM 升频设置同步失败：$error');
          }),
    );
  }

  void _syncTrackTransitions() {
    final playback = _playback;
    if (playback == null) return;
    final options = (
      smart: _settings.flag('smartTransition'),
      keepOutro: _settings.flag('keepOutro'),
      fade: _settings.flag('trackFade'),
      fadeMs: (_settings.number('trackFadeSeconds') * 1000).round(),
      playPauseFade: _settings.flag('playPauseFade'),
    );
    if (_requestedTrackTransitions == options) return;
    _requestedTrackTransitions = options;
    unawaited(
      playback
          .setTrackTransitions(
            smartEnabled: options.smart,
            keepOutro: options.keepOutro,
            fadeEnabled: options.fade,
            fadeDurationMs: options.fadeMs,
            playPauseFadeEnabled: options.playPauseFade,
          )
          .onError<Exception>((error, _) {
            if (_requestedTrackTransitions == options) {
              _requestedTrackTransitions = null;
            }
            debugPrint('播放过渡设置同步失败：$error');
          }),
    );
  }

  void _syncShuffleRule() {
    if (_iosRemote && _playback != null) return;
    final options = (
      rule: _settings.shuffleRule,
      recentCount: _settings.shuffleRecentCount,
    );
    if (_requestedShuffleRule == options) return;
    _requestedShuffleRule = options;
    final playback = _playback;
    if (playback == null) {
      _player.setSampleShuffleRule(options.rule, options.recentCount);
      return;
    }
    unawaited(
      playback
          .setShuffleRule(options.rule, recentCount: options.recentCount)
          .onError<Exception>((error, _) {
            if (_requestedShuffleRule == options) _requestedShuffleRule = null;
            debugPrint('随机规则同步失败：$error');
          }),
    );
  }

  String? _linkedPeer;

  void _syncLinkSession() {
    final peer = _sampleLinkDirectory!.connected;
    if (peer?.id == _linkedPeer) return;
    _linkedPeer = peer?.id;
    if (peer == null) {
      _remote.disconnect();
    } else {
      _remote.open(SampleRemote(device: peer.name), sample: true);
    }
  }

  /// 切到后台时立即写出还没保存的设置，免得进程被系统回收时丢掉最后一次改动。
  @override
  void didHaveMemoryPressure() => CoverImage.clearCachedBytes();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _autoScanInForeground = true;
      _syncAutoScan();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _autoScanInForeground = false;
      _syncAutoScan();
    }
    if (_iosRemote &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      final share = _remote.companion?.phoneLibrary;
      if (share != null) unawaited(share.stop());
    }
    _subscriptions?.setForeground(_autoScanInForeground);
    _plugins.setForeground(state == AppLifecycleState.resumed);
    _remote.setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) _restoreLink();
    if (state != AppLifecycleState.inactive) {
      _playbackLyrics?.setBackground(state != AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed) {
      _dsp?.retry();
      _syncAudioMixing();
      _syncAudioRoute();
    }
    if (state == AppLifecycleState.resumed && !_iosRemote) {
      _syncUsbAutoRequest();
      _syncDsdMode();
      _syncPcmUpsampling();
      _syncTrackTransitions();
      _syncShuffleRule();
      _androidAudio?.sync();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_settings.flush());
      unawaited(_pageMemory.flush());
      unawaited(_plugins.flush());
    }
  }

  @override
  void dispose() {
    unawaited(_incomingAudio?.cancel());
    _iosLibrary?.dispose();
    if (_nativeLink && _playback != null) _phonePresence.dispose();
    unawaited(_coverScans?.cancel());
    if (_pairingLinks case final subscription?) {
      unawaited(subscription.cancel());
    }
    _remote.removeListener(_rememberLinkSession);
    _remote.removeListener(_syncCastOutput);
    _linkOpen.dispose();
    if (_playback != null) const LocalLinkStreams().bind(null);
    unawaited(_pageMemory.flush());
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_syncAutoScan);
    _autoScanInForeground = false;
    _syncAutoScan();
    _dsp?.dispose();
    _androidAudio?.dispose();
    _homeWidgets?.dispose();
    _careWrites?.cancel();
    _subscriptions?.dispose();
    _autoLyrics?.dispose();
    _playbackLyrics?.dispose();
    if (_playback != null) _player.removeListener(_syncSoundProfile);
    _settings.removeListener(_syncAudioMixing);
    _settings.removeListener(_syncAudioRoute);
    _settings.removeListener(_syncUsbAutoRequest);
    _settings.removeListener(_syncDsdMode);
    _settings.removeListener(_syncPcmUpsampling);
    _settings.removeListener(_syncTrackTransitions);
    _settings.removeListener(_syncShuffleRule);
    _settings.removeListener(_syncLook);
    _settings.removeListener(_syncTheme);
    _themeClock
      ..removeListener(_syncThemeMode)
      ..dispose();
    _background.dispose();
    if (widget.settings == null) _settings.dispose();
    // 目录与投放监听会话和播放器，先于它们释放。
    _directory?.dispose();
    if (_directory == null) _sampleLinkDirectory?.dispose();
    _cast?.dispose();
    _remote.dispose();
    _plugins.removeListener(_syncTheme);
    _plugins.dispose();
    _player.dispose();
    super.dispose();
  }

  CompanionSession _session(LinkTarget target) => CompanionSession(
    target,
    credentials: _nativeLink ? const EchoLinkPlatform() : null,
    phoneLibraryHost: _deviceLibrary != null
        ? const EchoPhoneLibraryHost()
        : _iosRemote && _playback != null
        ? _iosSharing
        : null,
    songStorage: _playback == null
        ? null
        : EchoSongStorage(
            saveToDownloads: () => _settings.text('receivedPath') == 'Download',
          ),
    platform: defaultTargetPlatform.name,
  );

  void _syncCastOutput() {
    final cast = _cast;
    if (_remote.remoteMode && cast?.active != null) unawaited(cast!.stop());
  }

  void _rememberLinkSession() {
    final session = _remote.companion;
    if (session == null ||
        identical(session, _rememberedSession) ||
        _remote.connectedDevice == null) {
      return;
    }
    _rememberedSession = session;
    _savedLinkDevices.remember(session);
  }

  Future<void> _confirmPairingLink(String address) async {
    if (_pairingPrompt) return;
    final LinkTarget target;
    try {
      target = LinkTarget.parse(address);
    } on FormatException {
      return;
    }
    if (target.pairingId == null && target.token == null) return;
    _pairingPrompt = true;
    try {
      await WidgetsBinding.instance.endOfFrame;
      final context = _navigator.currentContext;
      if (!mounted || context == null || !context.mounted) return;
      final l10n = context.l10n;
      final accepted = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.linkPairThisComputer(target.origin.authority)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.pair),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;
      final result = _linkDirectory.add(address);
      _linkOpen.value++;
      final outcome = await result;
      // 局域网授权入口已在设备页显示。其余错误只展示电脑地址，不回显配对参数。
      if (!mounted ||
          !context.mounted ||
          outcome == LinkAddResult.localNetworkDenied) {
        return;
      }
      final message = linkAddLabel(context, outcome, target.origin.authority);
      if (message == null) return;
      await showEchoDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.close),
            ),
          ],
        ),
      );
    } finally {
      _pairingPrompt = false;
    }
  }

  Widget _linkPage(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _linkOpen,
    builder: (context, pairingOpen, _) => TabNavigator(
      key: ValueKey(pairingOpen),
      root: (_) => LinkHubPage(
        data: _hub,
        directory: _linkDirectory,
        remote: _remote,
        services: widget.preview
            ? const LinkHubServices()
            : LinkHubServices(
                iosAudio: _iosRemote ? const IosAudioFiles() : null,
                phone: _player.isNative ? _player : null,
                library: _deviceLibrary,
                listening: ListeningRooms.device,
                cast: _castOutputs,
                wifiTransfer: AppUpdates.isAndroid
                    ? const WifiTransfer()
                    : null,
              ),
        rememberTab: pairingOpen == 0,
        broadcasts: _hubBroadcasts,
        cloud: _cloud,
        navidrome: _navidrome,
        initialTab:
            pairingOpen == 0 &&
                widget.preview &&
                const [
                  'cloud',
                  'navidrome',
                ].contains(const String.fromEnvironment('ECHO_PAGE'))
            ? 1
            : 0,
      ),
    ),
  );

  void _syncSoundProfile() {
    final route = _player.nativeState.audioRouteKey;
    if (route == _currentSoundRoute) return;
    _currentSoundRoute = route;
    OutputSoundProfiles(_settings).applyDeviceDefault(route);
  }

  void _refreshTrackLyrics(String id) {
    _deviceLyrics?.invalidateAll();
    _player.refreshLyrics(id);
  }

  Future<List<LyricLine>> _lyricsFor(Track track) async =>
      _autoLyrics?.forTrack(track) ?? await _originalLyricsFor(track);

  Future<List<LyricLine>> _originalLyricsFor(Track track) async {
    if (widget.preview) {
      return PcPreviewSongs.lyricsFor(track.id) ?? sampleLyrics;
    }
    if (track.id.startsWith('radio:') || track.id.startsWith('podcast:')) {
      return [];
    }
    List<LyricLine> parse(String? text) =>
        text == null ? const [] : LyricsParser.parse(text).lines;

    Future<List<LyricLine>> networkFallback() async {
      if (_player.track?.id != track.id || !_settings.flag('onlineLyrics')) {
        return const [];
      }
      final lines = await _trackNetworkLyrics.load(track);
      return _player.track?.id == track.id && _settings.flag('onlineLyrics')
          ? lines
          : const [];
    }

    Future<List<LyricLine>> withFallback(
      Future<List<LyricLine>> Function() source,
      bool Function() current, {
      bool Function()? instrumental,
    }) async {
      if (!current()) return const [];
      List<LyricLine> lines;
      try {
        lines = await source();
      } on Exception {
        lines = const [];
      }
      if (!current()) return const [];
      if (instrumental?.call() == true ||
          lines.any((line) => line.text.trim().isNotEmpty)) {
        return lines;
      }
      final fallback = await networkFallback();
      return current() ? fallback : const [];
    }

    final state = _player.nativeState;
    if (PluginSourceMedia.isPluginTrack(track.id)) {
      if (state.trackId != track.id || !state.sourceMetadataReady) return [];
      return withFallback(
        () async => parse(await const PluginSourceMedia().lrc(track.id)),
        () =>
            _player.nativeState.trackId == track.id &&
            _player.nativeState.sourceMetadataReady,
      );
    }
    if ((track.id == state.trackId ? state.navidromeSong : null)
        case final resource?) {
      return withFallback(
        () async => parseNavidromeLyrics(
          await const NavidromeLibrary().lyrics(
            resource,
            artist: track.artist,
            title: track.title,
          ),
        ),
        () =>
            _player.nativeState.trackId == track.id &&
            _player.nativeState.navidromeSong == resource,
      );
    }
    final session = _remote.companion;
    final device = _remote.connectedDevice;
    if (track.id == state.trackId && state.linkTrackId != null) {
      if (session != null &&
          device != null &&
          state.linkSourceKey == linkPlaybackSourceKey(session, device)) {
        var instrumental = false;
        return withFallback(
          () => loadPcLyrics(
            session,
            state.linkTrackId!,
            onInstrumental: () => instrumental = true,
          ),
          () =>
              _player.nativeState.trackId == track.id &&
              _player.nativeState.linkSourceKey == state.linkSourceKey &&
              identical(session, _remote.companion),
          instrumental: () => instrumental,
        );
      }
      return networkFallback();
    }
    if (_iosRemote) {
      final priority = _settings.text('lyricsPriority');
      const files = IosAudioFiles();
      bool current() => _player.nativeState.trackId == track.id;
      IosLocalLyrics? documents;
      try {
        documents = IosLocalLyrics(await files.lyricsDocuments(track.id));
        if (!current()) return const [];
        final selected = documents.selected;
        if (selected.isNotEmpty) return documents.adjusted(selected);
      } on Exception {
        if (!current()) return const [];
      }
      Future<List<LyricLine>> local() async =>
          documents?.local(sidecarFirst: priority == '同名 .lrc 文件') ?? const [];

      if (priority == '网络歌词') {
        final online = await networkFallback();
        if (!current()) return const [];
        final lines = online.isNotEmpty ? online : await local();
        return documents?.adjusted(lines) ?? lines;
      }
      final lines = await withFallback(local, current);
      return documents?.adjusted(lines) ?? lines;
    }
    if (track.id.startsWith('cloud:') || track.id.startsWith('incoming:')) {
      bool current() => _player.nativeState.trackId == track.id;
      Future<List<LyricLine>> local() async => DeviceLyrics.displayLines(
        await const LocalLibraryFiles().openedLyrics(track.id),
      );
      if (_settings.text('lyricsPriority') == '网络歌词') {
        final online = await networkFallback();
        if (online.isNotEmpty || !current()) return online;
        return local();
      }
      return withFallback(local, current);
    }
    return await _deviceLyrics?.load(track) ?? [];
  }

  Widget _tagEditing(Widget child) {
    if (widget.preview) {
      return TagEditorHost(
        read: sampleTagValues,
        save: (_, draft) => sampleSaveTags(draft),
        genres: sampleGenres,
        pickLyrics: pickSampleLyricsFile,
        isPreview: true,
        child: child,
      );
    }
    final library = _deviceLibrary;
    if (library == null) return child;
    return TagEditorHost(
      read: (track) => readDeviceTags(library, track.id),
      save: (track, draft) async {
        await saveDeviceTags(library, track.id, draft);
        _refreshTrackLyrics(track.id);
        return true;
      },
      pickCover: const LocalLibraryFiles().pickCover,
      pickLyrics: (_) async {
        final file = await library.chooseLyricsFile();
        return file == null ? null : (name: file.name, text: file.text);
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'ECHO',
    locale: appLocale(_look.language),
    localizationsDelegates: appLocalizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    localeListResolutionCallback: resolveAppLocale,
    debugShowCheckedModeBanner: false,
    theme: _lightTheme,
    darkTheme: _darkTheme,
    themeMode: switch (_themeSetting) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => _themeClock.mode,
    },
    themeAnimationDuration: const Duration(milliseconds: 380),
    themeAnimationCurve: Curves.easeInOutCubic,
    builder: (context, child) => LayoutBuilder(
      builder: (context, viewport) {
        final mq = MediaQuery.of(context);
        return PageMemoryScope(
          memory: _pageMemory,
          child: EchoPalettes(
            light: _lightTheme.extension<EchoColors>()!,
            dark: _darkTheme.extension<EchoColors>()!,
            child: PluginScope(
              controller: _plugins,
              child: SettingsScope(
                settings: _settings,
                child: BackgroundScope(
                  background: _background,
                  child: HeadphoneCatalogScope(
                    catalog: _headphones,
                    child: MotionPreference(
                      calm: _look.motion == '减弱',
                      child: MediaQuery(
                        data: mq.copyWith(
                          size: viewport.biggest,
                          textScaler: TextScaler.linear(
                            mq.textScaler.scale(1) * _look.textScale,
                          ),
                          disableAnimations:
                              mq.disableAnimations || _look.motion == '关闭',
                        ),
                        child: ListenableBuilder(
                          listenable: _remote,
                          child: PlayerScope(
                            player: _player,
                            child: AppUpdateHost(
                              navigator: _navigator,
                              platform: !widget.preview && AppUpdates.isAndroid
                                  ? const AppUpdates()
                                  : null,
                              autoEnabled: () => _settings.flag('autoUpdate'),
                              source: () => _settings.text('updateSource'),
                              child: NfcMusicHost(
                                navigator: _navigator,
                                service: !widget.preview && AppUpdates.isAndroid
                                    ? const NfcMusic()
                                    : null,
                                child: KeyboardDismiss(
                                  child: IosLibraryScope(
                                    notifier: _iosLibrary,
                                    child: LibraryOverviewScope(
                                      source: _libraryOverview,
                                      child: UsbVolumeHud(
                                        events: _usbVolumeKeys,
                                        // 首次进入时引导页自己描出字标，
                                        // 不再叠一遍开场。
                                        child: LaunchIntro(
                                          enabled:
                                              !_onboarding &&
                                              (widget.launchIntro ||
                                                  widget.preview &&
                                                      const String.fromEnvironment(
                                                            'ECHO_PAGE',
                                                          ) ==
                                                          'launch'),
                                          child: OnboardingReplay(
                                            show: _replayOnboarding,
                                            child: _tagEditing(child!),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          builder: (_, child) => ConnectedDevice(
                            name: _remote.connectedPlayback?.device,
                            sample:
                                _remote.preview &&
                                _remote.connectedPlayback != null,
                            remoteMode:
                                _remote.remoteMode && _remote.canUseRemoteMode,
                            controller: _remote,
                            directory: _linkDirectory,
                            child: SubscriptionScope(
                              sync: _subscriptions,
                              child: child!,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
    home: widget.preview && const String.fromEnvironment('ECHO_PAGE') == 'pcDsp'
        ? const SamplePcDspPage()
        : const String.fromEnvironment('ECHO_PAGE') == 'plugins'
        ? const Scaffold(body: PluginsPage())
        : _startOn(
            AppShell(
              remote: _remote,
              openLink: _linkOpen,
              initialTab: !widget.preview
                  ? (_remote.pcOutputOnly ? 2 : 0)
                  : switch (const String.fromEnvironment('ECHO_PAGE')) {
                      'cloud' || 'navidrome' => 2,
                      'headphone' ||
                      'soundPresets' ||
                      'effects' ||
                      'mseb' ||
                      'balance' ||
                      'loudness' ||
                      'upsampling' ||
                      'sound' ||
                      'echoPro' ||
                      'about' ||
                      'background' => 3,
                      _ => 0,
                    },
              initialSettingsPage: !widget.preview
                  ? null
                  : switch (const String.fromEnvironment('ECHO_PAGE')) {
                      'headphone' => 'headphoneEq',
                      'soundPresets' => 'soundPresets',
                      'effects' => 'effects',
                      'mseb' => 'mseb',
                      'balance' => 'balance',
                      'loudness' => 'loudness',
                      'upsampling' => 'upsampling',
                      'sound' => 'sound',
                      'echoPro' => 'echoPro',
                      'about' => 'about',
                      'background' => 'background',
                      _ => null,
                    },
              feed:
                  _library?.homeFeed ??
                  const HomeFeed(
                    mixes: [],
                    samplePcTrack: null,
                    recentAlbums: [],
                    pcAlbums: [],
                    frequent: [],
                    queue: [],
                  ),
              catalog: _library,
              deviceLibrary: _deviceLibrary,
              iosAudioFiles: _iosRemote ? const IosAudioFiles() : null,
              // 真实曲库读原生播放历史；样例与网页用固定数据。
              history: _deviceLibrary != null
                  ? const DeviceListeningHistory()
                  : _library != null
                  ? SampleListeningHistory()
                  : null,
              // 样例模式用固定的投送设备和歌词；真实模式只有本机，歌词读本机曲库。
              castTargets: widget.preview
                  ? sampleCastTargets
                  : const [CastTarget.local],
              lanCast: _castOutputs,
              lyrics: _lyricsFor,
              onLyricsChanged: _deviceLyrics == null && _iosLibrary == null
                  ? null
                  : _refreshTrackLyrics,
              onIosLyricsChanged: _iosRemote ? _refreshTrackLyrics : null,
              linkPage: _linkPage,
              broadcasts: widget.preview ? null : BroadcastLibrary.device,
              listening: widget.preview ? null : ListeningRooms.device,
              linkDirectory: _linkDirectory,
            ),
          ),
  );

  /// 样例 `ECHO_PAGE=tags` 启动后直接打开第一首本机曲目的标签编辑。
  Widget _startOn(Widget shell) => _withOnboarding(
    widget.preview && const String.fromEnvironment('ECHO_PAGE') == 'tags'
        ? SampleTagEditorStart(track: _library!.local.first, child: shell)
        : shell,
  );

  /// 引导期间外壳停掉动画时钟、不进无障碍树；回声出发时恢复，
  /// 首页的进场动画在圈里接着播，铺满后移除引导。
  Widget _withOnboarding(Widget shell) => Stack(
    children: [
      Positioned.fill(
        child: TickerMode(
          enabled: !_onboarding || _onboardingLeaving,
          child: ExcludeSemantics(
            excluding: _onboarding && !_onboardingLeaving,
            child: shell,
          ),
        ),
      ),
      if (_onboarding)
        Positioned.fill(
          child: OnboardingPage(
            onLeave: () => setState(() => _onboardingLeaving = true),
            onDone: _finishOnboarding,
          ),
        ),
    ],
  );

  void _finishOnboarding(bool openLink) {
    setState(() {
      _onboarding = false;
      _onboardingLeaving = false;
    });
    _settings.set('onboarded', true);
    if (openLink) _linkOpen.value++;
  }

  /// 设置里「再看一遍」：盖在当前界面上，结束后回到原处。
  void _replayOnboarding() {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    late final Route<void> route;
    route = onboardingReplayRoute(
      onDone: (openLink) {
        if (route.isActive) navigator.removeRoute(route);
        if (openLink) _linkOpen.value++;
      },
    );
    navigator.push(route);
  }
}
