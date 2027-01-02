import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/duo/duo_session.dart';
import '../design/sheet_frame.dart';
import '../design/adaptive_layout.dart';
import '../design/colors.dart';
import '../design/cover_tint.dart';
import '../design/glass.dart';
import '../design/motion.dart';
import '../design/motion_transform.dart';
import '../design/page_surface.dart';
import '../design/toast.dart';
import '../features/backdrop/app_background.dart';
import '../features/connect/connected_device.dart';
import '../features/connect/pc_catalog_page.dart';
import '../features/connect/remote_controller.dart';
import '../features/connect/remote_mini_player.dart';
import '../features/home/home_feed.dart';
import '../features/home/home_page.dart';
import '../features/home/side_menu.dart';
import '../features/connect/hub/link_directory.dart';
import '../features/library/album_page.dart';
import '../features/library/catalog_playlist_actions.dart';
import '../features/library/playing_playlist.dart';
import '../features/library/device_album_catalog.dart';
import '../features/library/device_library_page.dart';
import '../features/library/device_library_sources.dart';
import '../features/library/ios_library_sources.dart';
import '../features/library/ios_library_model.dart';
import '../features/library/library_page.dart';
import '../features/library/track.dart';
import '../features/player/mini_player.dart';
import '../features/lyrics/lyric_line.dart';
import '../features/connect/hub/cast_outputs.dart';
import '../features/player/player_options.dart';
import '../features/player/player_page.dart';
import '../features/player/queue_sheet.dart';
import '../features/player/player_controller.dart';
import '../features/player/signal_path.dart';
import '../features/player/signal_path_sheet.dart';
import '../features/search/global_search.dart';
import '../features/settings/keyboard_shortcuts_help.dart';
import '../features/settings/output_info.dart';
import '../features/settings/settings_controller.dart';
import '../features/settings/settings_routes.dart';
import '../features/settings/settings_tab.dart';
import '../l10n/localization.dart';
import 'keyboard_shortcuts.dart';
import 'nav_bar.dart';
import 'tablet_player_bar.dart';
import 'tablet_sidebar.dart';
import '../design/echo_icons.dart';
import '../features/broadcast/broadcast_screens.dart';
import '../features/listening/listening_page.dart';
import 'player_dock.dart';
import 'search_shortcuts.dart';
import 'tab_navigator.dart';
import 'tab_reselect.dart';
import '../design/page_memory.dart';
import '../features/history/history_page.dart';
import '../features/library/unified_search_page.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;

/// 应用外壳：四个主页面（首页、曲库、互联、设置）、悬浮的迷你播放条与导航胶囊。
///
/// 页面切换用淡出后淡入上移（fade-through）；未选中的页面保留状态但关闭动画时钟。
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.remote,
    required this.feed,
    required this.catalog,
    this.deviceLibrary,
    this.iosAudioFiles,
    this.history,
    required this.linkPage,
    this.castTargets = const [CastTarget.local],
    this.lanCast,
    this.lyrics = _noLyrics,
    this.onLyricsChanged,
    this.onIosLyricsChanged,
    this.initialTab = 0,
    this.initialSettingsPage,
    this.openLink,
    this.broadcasts,
    this.listening,
    this.linkDirectory,
  });

  final RemoteController remote;
  final HomeFeed feed;
  final LibraryCatalog? catalog;
  final LocalMusicLibrary? deviceLibrary;
  final IosAudioFiles? iosAudioFiles;

  /// 听歌记录的数据来源，首页右上角入口用。
  final ListeningHistorySource? history;
  final WidgetBuilder linkPage;
  final int initialTab;
  final ValueNotifier<int>? openLink;

  /// 样例入口：设置标签启动后直接打开的子页面。
  final String? initialSettingsPage;

  /// 播放页「播放到」列表，第一个是本机。
  final List<CastTarget> castTargets;

  /// 「播放到」里的 DLNA / Chromecast，与互联页共用同一份投放状态。
  final CastOutputs? lanCast;

  /// 侧边菜单里的电台、播客与一起听歌；为空时不显示对应入口。
  final BroadcastLibrary? broadcasts;
  final ListeningRooms? listening;

  /// 侧边菜单顶部的 Echo Link 电脑列表，与互联页共用。
  final LinkDirectory? linkDirectory;

  /// 播放页歌词来源。
  final Future<List<LyricLine>> Function(Track track) lyrics;
  final ValueChanged<String>? onLyricsChanged;
  final ValueChanged<String>? onIosLyricsChanged;

  static Future<List<LyricLine>> _noLyrics(Track _) async => const [];

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final _memory = PageMemory.maybeOf(context);
  late int _tab =
      _memory?.index('active-tab', 4, fallback: widget.initialTab) ??
      widget.initialTab;
  late final _visited = <int>{_tab};

  /// 每个标签子树的根，再点当前标签时在里面找导航栈或列表。
  final _tabKeys = [for (var i = 0; i < 4; i++) GlobalKey()];
  final _dockCollapsed = ValueNotifier(false);
  final _dockGlass = BackdropKey();
  bool _foldedByList = false;
  double _listTravel = 0;

  void _expandAfterBrowsing() {
    _listTravel = 0;
    if (!_foldedByList) return;
    _foldedByList = false;
    _dockCollapsed.value = false;
  }

  // 只跟随用户在曲库的纵向拖动。恢复位置、自动定位和横滑不收起导航。
  bool _browseScroll(ScrollNotification event) {
    if (_tab != 1 || event.metrics.axis != Axis.vertical || event.depth != 0) {
      return false;
    }
    if (event is ScrollStartNotification) _listTravel = 0;
    if (event is! ScrollUpdateNotification || event.dragDetails == null) {
      return false;
    }
    final delta = event.scrollDelta ?? 0;
    if (delta * _listTravel < 0) _listTravel = 0;
    _listTravel += delta;
    if (_listTravel < -20 || event.metrics.extentBefore <= 8) {
      _expandAfterBrowsing();
    } else if (!_dockCollapsed.value &&
        _listTravel >= 56 &&
        event.metrics.extentBefore > 72 &&
        event.metrics.maxScrollExtent > event.metrics.viewportDimension) {
      _foldedByList = true;
      _dockCollapsed.value = true;
    }
    return false;
  }

  /// 侧边菜单露出的比例：外壳整体跟着右移一点，像被面板推开。
  final _menuProgress = ValueNotifier(0.0);

  /// 真实模式下首页打开专辑用本机曲库；样例模式沿用样例曲库。
  late final LibraryCatalog? _homeCatalog =
      widget.catalog ??
      switch (widget.deviceLibrary) {
        final library? => DeviceAlbumCatalog(library),
        null => null,
      };

  /// 第一次打开播放页时才创建，关掉播放页后保留投送目标与睡眠定时。
  PlayerOptions? _options;
  PlayerController? _pendingPlayer;
  Timer? _playerRestoreTimeout;
  bool _playerOpen = false;

  void _cancelPlayerRestore() {
    _pendingPlayer?.removeListener(_restorePlayer);
    _pendingPlayer = null;
    _playerRestoreTimeout?.cancel();
  }

  void _restorePlayer() {
    final player = _pendingPlayer;
    if (!mounted || player == null || player.track == null) return;
    _cancelPlayerRestore();
    final showingRoot = ModalRoute.of(context)?.isCurrent ?? true;
    if (!showingRoot ||
        widget.remote.remoteMode ||
        widget.lanCast?.active != null) {
      _memory?.write('player/open', null);
      return;
    }
    _openPlayer(context);
  }

  Future<void> _openPlayer(BuildContext source) async {
    if (_playerOpen) return;
    _playerOpen = true;
    _memory?.write('player/open', true);
    try {
      await openPlayerPage(
        source,
        PlayerPageConfig(
          options: _playerOptions,
          lyrics: widget.lyrics,
          onLyricsChanged: widget.onLyricsChanged,
          onOpenLink: _showDevices,
          broadcasts: widget.broadcasts,
          addToPlaylist: _addToPlaylist,
        ),
      );
    } finally {
      _playerOpen = false;
      if (mounted) _memory?.write('player/open', null);
    }
  }

  /// 歌单写入归属曲目所在的资料库。
  Future<void> _addToPlaylist(BuildContext context, Track track) async {
    if (PlayerScope.read(context).isNative) {
      await addPlayingTrack(context, track.id, ios: widget.iosAudioFiles);
      return;
    }
    if (widget.catalog case final catalog?) {
      for (final source in catalog.sources) {
        if (source.kind != SourceKind.device ||
            !catalog.tracksOf(source).contains(track)) {
          continue;
        }
        final add = catalogPlaylistAdder(
          context,
          catalog: catalog,
          source: source,
          track: track,
        );
        if (add != null) return add();
      }
    }
    if (context.mounted) {
      showEchoToast(context, context.l10n.addToPlaylistUnavailable);
    }
  }

  DuoSession? _duo;
  Route<void>? _duoRoute;

  void _displayDuo(bool visible) {
    if (!mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (!visible) {
      final route = _duoRoute;
      _duoRoute = null;
      if (route != null && route.isActive) navigator.removeRoute(route);
      return;
    }
    if (_duoRoute != null) return;
    _cancelPlayerRestore();
    final route = PageRouteBuilder<void>(
      settings: const RouteSettings(name: 'duo/display'),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      // System Back must still exit when the second display has no touch input.
      pageBuilder: (context, _, _) => PlayerPage(
        displayOnly: true,
        config: PlayerPageConfig(
          options: _playerOptions,
          lyrics: widget.lyrics,
          onOpenLink: () {},
        ),
      ),
    );
    _duoRoute = route;
    unawaited(
      navigator.push(route).whenComplete(() {
        if (mounted && _duoRoute == route) {
          _duoRoute = null;
          _duo?.exit();
        }
      }),
    );
  }

  PlayerOptions get _playerOptions => _options ??= PlayerOptions(
    player: PlayerScope.read(context),
    targets: widget.castTargets,
    lanCast: widget.lanCast,
    duo: _duo,
  );

  /// 侧边菜单顶部的本机曲目数：真实曲库查一次分页总数，样例读样例曲库。
  Future<int?> _trackCount() async {
    if (context.getInheritedWidgetOfExactType<IosLibraryScope>()?.notifier
        case final ios?) {
      return ios.index.playable.length;
    }
    if (widget.deviceLibrary case final library?) {
      try {
        return (await library.tracks(limit: 1)).totalCount;
      } on Exception {
        return null;
      }
    }
    return widget.catalog?.sources
        .where((s) => s.kind == SourceKind.device)
        .firstOrNull
        ?.trackCount;
  }

  /// 全局搜索：首页右上角和侧边菜单共用，推在首页的标签导航栈里。
  void _openSearch(NavigatorState pages) => pages.push(_searchRoute());

  Route<void> _searchRoute() => globalSearchRoute(
    library: widget.deviceLibrary,
    shortcuts: appSearchShortcuts(
      context.l10n,
      playerOptions: () => _playerOptions,
      selectTab: _select,
      broadcasts: widget.broadcasts,
      listening: widget.listening,
      history: widget.history,
    ),
  );

  KeyEventResult _handleKeyboardShortcut(KeyEvent event) {
    final shortcut = EchoKeyboardShortcut.match(event);
    if (shortcut == null) return KeyEventResult.ignored;
    final settings = context.getInheritedWidgetOfExactType<SettingsScope>();
    if (settings?.notifier?.flag(keyboardShortcutsKey) != true) {
      return KeyEventResult.ignored;
    }

    final focus = FocusManager.instance.primaryFocus?.context;
    final focusRoute = focus == null ? null : ModalRoute.of(focus);
    if (focus?.widget is EditableText ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null ||
        focusRoute is PopupRoute<Object?>) {
      return KeyEventResult.ignored;
    }

    final shellCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (!shellCurrent &&
        !(shortcut.playback &&
            focusRoute is PlayerPageRoute &&
            focusRoute.isCurrent)) {
      return KeyEventResult.ignored;
    }
    if (shortcut.playback) {
      shortcut.runPlayback(
        player: PlayerScope.read(context),
        remote: widget.remote,
        cast: widget.lanCast,
      );
    } else if (shortcut.tab case final tab?) {
      _selectFromSidebar(tab);
    } else if (shortcut == EchoKeyboardShortcut.search) {
      _pushHome('search', _searchRoute);
    } else {
      unawaited(showKeyboardShortcutsHelp(context));
    }
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_handleKeyboardShortcut);
    widget.openLink?.addListener(_openLink);
    if ((widget.deviceLibrary != null ||
            widget.iosAudioFiles != null && !widget.remote.pcOutputOnly) &&
        context.getInheritedWidgetOfExactType<SettingsScope>()?.notifier?.flag(
              'openSongsOnLaunch',
            ) ==
            true) {
      _tab = 1;
      _memory?.write('player/open', null);
      _memory?.write('library/routes', null);
      if (widget.iosAudioFiles != null) {
        _memory?.write('ios-library/source', 0);
        _memory?.write('ios-library/view', 'songs');
      } else {
        _memory?.write('android-library/pc', null);
        _memory?.write('local/main/kind', 'songs');
      }
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final player = PlayerScope.read(context);
      final playback = LocalPlayback.device;
      if (player.isNative && playback != null) {
        _duo = DuoSession(
          player: player,
          playback: playback,
          output: Listenable.merge([widget.remote, widget.lanCast]),
          isLocal: () =>
              !widget.remote.remoteMode && widget.lanCast?.active == null,
          onDisplay: _displayDuo,
          onFailure: () {
            if (mounted) showEchoToast(context, context.l10n.duoUnavailable);
          },
          // The deck reads the player through the shell's context, so its
          // texts match the single-screen sheets exactly.
          outputInfo: () => mounted ? OutputInfo.of(context) : null,
          signalPath: () {
            if (!mounted) return null;
            final track = player.track;
            return track == null
                ? null
                : buildSignalPath(
                    signalInputsOf(context, _options, track),
                    context.l10n,
                  );
          },
          l10n: () => mounted ? context.l10n : null,
          // Diagnostics come straight from native; the deck lays the map out.
          usbDiagnostics: () =>
              mounted ? const AndroidAudioSettings().usbDiagnostics() : null,
          // The deck's library pages read the same device catalog as the
          // single screen; null on hosts without one.
          library: widget.deviceLibrary,
        );
      }
    }
    if (_memory?.read<bool>('player/open') == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _memory?.read<bool>('player/open') != true) return;
        _pendingPlayer = PlayerScope.read(context)..addListener(_restorePlayer);
        _playerRestoreTimeout = Timer(const Duration(seconds: 4), () {
          _cancelPlayerRestore();
          _memory?.write('player/open', null);
        });
        _restorePlayer();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _duo?.localeTag = Localizations.localeOf(context).toLanguageTag();
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openLink != widget.openLink) {
      oldWidget.openLink?.removeListener(_openLink);
      widget.openLink?.addListener(_openLink);
    }
    // 外壳拿到新配置时各标签页重新取值；只切标签时沿用同一批实例。
    _pages.clear();
  }

  /// 各标签页的子树配置。切标签只改动画与底栏，给标签页同一个实例，
  /// 它们整棵子树都不重建，切换首帧不会卡一下。
  final _pages = <int, Widget>{};
  int? _settingsTrackCount;

  Widget _cachedPage(int i) {
    if (i == 3) {
      final count = _libraryTrackCount;
      if (count != _settingsTrackCount) {
        _settingsTrackCount = count;
        _pages.remove(3);
      }
    }
    return _pages[i] ??= _page(i);
  }

  int? get _libraryTrackCount => switch (widget.catalog?.sources) {
    final sources? when sources.isNotEmpty => sources.first.trackCount,
    _ => null,
  };

  void _openLink() => _select(2);

  void _showDevices() {
    // 和配对入口共用设备页定位，普通点击「互联」仍保留子页和滚动位置。
    _memory?.setOffset('link/devices', 0);
    final request = widget.openLink;
    if (request == null) return _openLink();
    request.value++;
  }

  VoidCallback? _controlPicker(ConnectedDevice device, bool casting) =>
      !casting &&
          !widget.remote.pcOutputOnly &&
          device.name != null &&
          widget.remote.canUseRemoteMode
      ? _chooseControls
      : null;

  Future<void> _chooseControls() async {
    final remote = widget.remote;
    final pc = remote.connectedPlayback;
    if (!remote.canUseRemoteMode || pc == null || remote.pcOutputOnly) return;
    final session = remote.companion;
    final player = PlayerScope.read(context);
    final l = context.l10n;
    final selected = await showEchoSheet<bool>(
      context,
      builder: (context) => ListenableBuilder(
        listenable: Listenable.merge([player, remote]),
        builder: (context, _) {
          final current = remote.connectedPlayback;
          final available =
              identical(session, remote.companion) &&
              current != null &&
              remote.canUseRemoteMode;
          Widget target(
            bool computer,
            String name,
            String? title,
            bool playing,
          ) {
            final active = computer == remote.remoteMode;
            return ListTile(
              enabled: !computer || available,
              selected: active,
              leading: Icon(
                computer
                    ? Icons.desktop_windows_rounded
                    : Icons.smartphone_rounded,
              ),
              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                computer && !available
                    ? l.remoteConnectionInterrupted
                    : title == null || title.isEmpty
                    ? l.selectTrackToPlay
                    : [playing ? l.playing : l.paused, title].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: active ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop(context, computer),
            );
          }

          return SheetFrame(
            title: l.controlPlaybackOn,
            note: l.controlPlaybackHint,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        target(
                          false,
                          l.thisPhone,
                          player.track?.title,
                          player.playing,
                        ),
                        target(
                          true,
                          pc.device,
                          current?.title,
                          current?.playing ?? false,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted ||
        selected == null ||
        !identical(remote, widget.remote) ||
        !identical(session, remote.companion) ||
        !remote.canUseRemoteMode ||
        widget.lanCast?.active != null) {
      return;
    }
    remote.setRemoteMode(selected);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_handleKeyboardShortcut);
    widget.openLink?.removeListener(_openLink);
    _cancelPlayerRestore();
    _duo?.dispose();
    _options?.dispose();
    _dockCollapsed.dispose();
    _menuProgress.dispose();
    super.dispose();
  }

  void _select(int i) {
    if (i == _tab) return;
    _expandAfterBrowsing();
    if (!_playerOpen && _memory?.read<bool>('player/open') == true) {
      _cancelPlayerRestore();
      _memory?.write('player/open', null);
    }
    setState(() {
      _tab = i;
      _memory?.write('active-tab', i);
      _visited.add(i);
    });
  }

  void _reselect(int i) {
    final tab = _tabKeys[i].currentContext;
    if (tab != null) reselectTab(tab);
  }

  Widget _page(int i) => switch (i) {
    0 => TabNavigator(
      memoryKey: 'home/routes',
      restoreRoute: (settings) => switch (settings.name) {
        'memory/global-search' => _searchRoute(),
        'memory/history' when widget.history != null =>
          CupertinoPageRoute<void>(
            settings: settings,
            builder: (_) => HistoryPage(source: widget.history!),
          ),
        'memory/settings'
            when settings.arguments is String &&
                canRestoreSettingsPage(context, settings.arguments as String) =>
          settingsPageRoute(settings.arguments as String),
        _ => restoreAlbumRoute(_homeCatalog, settings),
      },
      root: (_) => HomePage(
        remote: widget.remote,
        feed: widget.feed,
        catalog: _homeCatalog,
        deviceLibrary: widget.deviceLibrary,
        history: widget.history,
        onOpenLibrary: () => _select(1),
        onOpenRemote: _showDevices,
        onOpenPlayer: () => unawaited(_openPlayer(context)),
        lanCast: widget.lanCast,
        onOpenSearch: _openSearch,
        menu: SideMenuServices(
          playerOptions: () => _playerOptions,
          broadcasts: widget.broadcasts,
          listening: widget.listening,
          trackCount: _trackCount,
          devices: widget.linkDirectory,
          onOpenLink: () => _select(2),
          onOpenSettings: () => _select(3),
          onSearch: _openSearch,
          searchIncludesMusic:
              widget.deviceLibrary != null ||
              widget.iosAudioFiles != null && !widget.remote.pcOutputOnly,
          progress: _menuProgress,
        ),
      ),
    ),
    1 => TabNavigator(
      memoryKey: 'library/routes',
      restoreRoute: (settings) {
        final library = widget.deviceLibrary;
        if (settings.name == 'memory/album') {
          return restoreAlbumRoute(_homeCatalog, settings);
        }
        if (library == null) return null;
        return switch (settings.name) {
          'memory/library-search' => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => UnifiedSearchPage(library: library),
          ),
          _ => restoreDeviceLibraryRoute(library, settings),
        };
      },
      root: (_) => switch (widget.deviceLibrary) {
        final library? => DeviceLibrarySources(
          library: library,
          remote: widget.remote,
        ),
        null when widget.catalog != null => LibraryPage(
          catalog: widget.catalog!,
        ),
        null => IosLibrarySources(
          service: widget.iosAudioFiles,
          onLyricsChanged: widget.onIosLyricsChanged,
          computer: ListenableBuilder(
            listenable: widget.remote,
            builder: (context, _) {
              final session = widget.remote.companion;
              if (session != null && widget.remote.connectedDevice != null) {
                return PcCatalogPage(
                  key: ObjectKey(session),
                  session: session,
                  remote: widget.remote,
                  phone: widget.remote.pcOutputOnly
                      ? null
                      : PlayerScope.read(context),
                );
              }
              return Center(
                child: FilledButton(
                  onPressed: _openLink,
                  child: Text(context.l10n.connectEchoLink),
                ),
              );
            },
          ),
        ),
      },
    ),
    2 => PageSurface(child: Builder(builder: widget.linkPage)),
    _ => Builder(
      builder: (context) => SettingsTab(
        initialPage: widget.initialSettingsPage,
        libraryTrackCount:
            IosLibraryScope.maybeOf(context)?.index.playable.length ??
            _libraryTrackCount,
      ),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    // 只订阅用到的几项：竖屏时键盘升降不重建外壳，键盘高度交给 [_TabMedia]。
    final padding = MediaQuery.paddingOf(context);
    final landscape = useLandscapeLayout(context);
    final horizontalDock = useLandscapeLayout(context, minWidth: 520);
    final dockVisible =
        !landscape || MediaQuery.viewInsetsOf(context).bottom == 0;
    // 平板横屏换成 PC 端的侧栏加底部播放栏。
    if (useTabletLandscape(context)) {
      return _systemBars(
        c,
        _tablet(context, c, padding, barVisible: dockVisible),
      );
    }
    final dockBottom = horizontalDock
        ? padding.bottom + 8
        : math.max(padding.bottom, 12.0) + 8;
    final dockHeight = horizontalDock
        ? math.max(MiniPlayer.height, EchoNavBar.height)
        : PlayerDock.expandedHeight;
    final contentBottom = dockVisible
        ? dockBottom + dockHeight + (horizontalDock ? 8 : 12)
        : 0.0;
    final sideInsets = landscape
        ? EdgeInsets.only(left: padding.left, right: padding.right)
        : EdgeInsets.zero;

    return _systemBars(
      c,
      _PlayerTint(
        child: Scaffold(
          backgroundColor: c.bg,
          resizeToAvoidBottomInset: landscape,
          body: ToastHost(
            bottom: dockVisible ? contentBottom - 2 : 8,
            child: _MenuPush(
              progress: _menuProgress,
              child: Stack(
                children: [
                  Padding(
                    padding: sideInsets,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _dockCollapsed,
                      builder: (_, collapsed, child) => _TabMedia(
                        landscape: landscape,
                        contentBottom:
                            collapsed && dockVisible && !horizontalDock
                            ? contentBottom - EchoNavBar.height - PlayerDock.gap
                            : contentBottom,
                        child: child!,
                      ),
                      child: NotificationListener<ScrollNotification>(
                        onNotification: horizontalDock || !dockVisible
                            ? null
                            : _browseScroll,
                        child: _tabs(),
                      ),
                    ),
                  ),
                  if (dockVisible)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _dockCollapsed,
                          builder: (context, collapsed, child) =>
                              AnimatedContainer(
                                duration: Motion.of(context, Motion.medium),
                                curve: Motion.emphasized,
                                height:
                                    dockBottom +
                                    (collapsed && !horizontalDock
                                        ? MiniPlayer.height
                                        : dockHeight) +
                                    48,
                                child: child,
                              ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  c.bg.withValues(alpha: 0),
                                  c.bg.withValues(alpha: .62),
                                ],
                                stops: const [0, .62],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (dockVisible)
                    Positioned(
                      left: sideInsets.left + 12,
                      right: sideInsets.right + 12,
                      bottom: dockBottom,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([widget.lanCast]),
                        builder: (context, _) {
                          // 遥控模式：迷你栏显示并控制电脑，点开进入互联页的设备卡片。
                          final casting = widget.lanCast?.active != null;
                          final device = ConnectedDevice.of(context);
                          final remote = device.remoteMode && !casting;
                          final chooseControls = _controlPicker(
                            device,
                            casting,
                          );
                          void open() => unawaited(_openPlayer(context));
                          Widget player(Widget? trailing) => _MiniSwap(
                            remote: remote,
                            child: remote
                                ? RemoteMiniPlayer(
                                    key: const ValueKey('remote'),
                                    remote: widget.remote,
                                    onOpen: _showDevices,
                                    onChooseControls: chooseControls,
                                    trailing: trailing,
                                  )
                                : MiniPlayer(
                                    key: const ValueKey('local'),
                                    onOpen: open,
                                    onChooseControls: chooseControls,
                                    onBrowse: () => _select(1),
                                    cast: widget.lanCast,
                                    lyrics: widget.lyrics,
                                    onQueue: casting
                                        ? null
                                        : () => showQueue(
                                            context,
                                            PlayerScope.read(context),
                                          ),
                                    trailing: trailing,
                                  ),
                          );
                          Widget nav(Widget? trailing) => EchoNavBar(
                            index: _tab,
                            onSelect: _select,
                            onReselect: _reselect,
                            trailing: trailing,
                          );
                          // 两块互不重叠的磨砂胶囊只读取一次背景，和页面卡片分组。
                          return GlassSurfaceGroup(
                            backdropKey: _dockGlass,
                            child: horizontalDock
                                ? Row(
                                    children: [
                                      Expanded(child: player(null)),
                                      const SizedBox(width: PlayerDock.gap),
                                      SizedBox(width: 208, child: nav(null)),
                                    ],
                                  )
                                : PlayerDock(
                                    collapsed: _dockCollapsed,
                                    onManualFold: () => _foldedByList = false,
                                    onOpenPlayer: remote
                                        ? _showDevices
                                        : !casting &&
                                              PlayerScope.of(context).track ==
                                                  null
                                        ? null
                                        : open,
                                    player: player,
                                    nav: nav,
                                  ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _systemBars(EchoColors c, Widget child) =>
      AnnotatedRegion<SystemUiOverlayStyle>(
        value:
            (c.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
                  statusBarColor: const Color(0x00000000),
                  systemNavigationBarColor: const Color(0x00000000),
                  systemNavigationBarContrastEnforced: false,
                ),
        child: child,
      );

  /// 四个标签页叠在一起，只显示当前的。手机与平板布局共用，
  /// 旋转时 [_tabKeys] 把各标签子树原样移过去。
  Widget _tabs() => Stack(
    children: [
      for (var i = 0; i < 4; i++)
        if (_visited.contains(i))
          _TabPane(
            key: ValueKey(i),
            active: i == _tab,
            child: _TabBackdrop(
              tab: i,
              child: PlayerOptionsScope(
                options: _playerOptions,
                child: KeyedSubtree(key: _tabKeys[i], child: _cachedPage(i)),
              ),
            ),
          ),
    ],
  );

  /// 侧栏里推到首页导航栈的入口（电台、播客等）；页面返回后不再高亮。
  String? _sideRoute;

  NavigatorState? _tabNavigator(int i) {
    NavigatorState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is NavigatorState) {
        found = e.state as NavigatorState;
        return;
      }
      e.visitChildElements(visit);
    }

    _tabKeys[i].currentContext?.visitChildElements(visit);
    return found;
  }

  /// 切到首页标签，把 [route] 推在首页栈底之上。
  void _pushHome(String id, Route<void> Function() route) {
    _select(0);
    setState(() => _sideRoute = id);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final nav = _tabNavigator(0);
      if (!mounted || nav == null) return;
      if (!popTabToRoot(nav)) {
        if (_sideRoute == id) setState(() => _sideRoute = null);
        return;
      }
      await nav.push(route());
      if (mounted && _sideRoute == id) setState(() => _sideRoute = null);
    });
  }

  void _selectFromSidebar(int i) {
    if (i == _tab && _sideRoute == null) {
      _reselect(i);
      return;
    }
    if (_sideRoute != null) {
      setState(() => _sideRoute = null);
      if (i == 0) {
        final nav = _tabNavigator(0);
        if (nav != null) popTabToRoot(nav);
      }
    }
    _select(i);
  }

  /// 平板横屏：PC 端式的左侧栏和贯通底部的播放栏，内容区夹在中间。
  Widget _tablet(
    BuildContext context,
    EchoColors c,
    EdgeInsets padding, {
    required bool barVisible,
  }) {
    final l10n = context.l10n;
    final barHeight = barVisible
        ? TabletPlayerBar.height + padding.bottom
        : 0.0;
    final sideWidth = TabletSidebar.width + padding.left;
    SidebarEntry tab(int i, String label, Widget Function(Color) icon) =>
        SidebarEntry(
          icon: icon,
          label: label,
          selected: _tab == i && _sideRoute == null,
          onTap: () => _selectFromSidebar(i),
        );
    SidebarEntry pushed(
      String id,
      String label,
      IconData icon,
      Widget Function(BuildContext) page,
    ) => SidebarEntry(
      icon: (color) => Icon(icon, size: 20, color: color),
      label: label,
      selected: _sideRoute == id,
      onTap: () => _pushHome(id, () => CupertinoPageRoute<void>(builder: page)),
    );
    final broadcasts = widget.broadcasts;
    final listening = widget.listening;
    final history = widget.history;
    final sidebar = TabletSidebar(
      onSearch: () => _pushHome('search', _searchRoute),
      main: [
        tab(0, l10n.home, (c) => EchoGlyph.echo(color: c, size: 21)),
        tab(1, l10n.library, (c) => EchoGlyph.library(color: c, size: 21)),
        if (history != null)
          pushed(
            'history',
            l10n.listeningHistory,
            Icons.history_rounded,
            (_) => HistoryPage(source: history, topLevel: true),
          ),
      ],
      groups: [
        (
          l10n.sideMenuListen,
          [
            if (broadcasts != null) ...[
              pushed(
                'radio',
                l10n.radio,
                Icons.sensors_rounded,
                (_) => RadioScreen(library: broadcasts),
              ),
              pushed(
                'podcasts',
                l10n.podcasts,
                Icons.podcasts_rounded,
                (_) => PodcastScreen(library: broadcasts),
              ),
            ],
            if (listening != null)
              pushed(
                'listening',
                l10n.listenTitle,
                Icons.headphones_rounded,
                (_) => ListeningPage(service: listening),
              ),
          ],
        ),
        (
          l10n.devices,
          [
            tab(
              2,
              l10n.link,
              (c) => Icon(Icons.devices_rounded, size: 20, color: c),
            ),
          ],
        ),
      ],
      settings: tab(
        3,
        l10n.settings,
        (c) => Icon(Icons.settings_outlined, size: 20, color: c),
      ),
    );

    return _PlayerTint(
      child: Scaffold(
        backgroundColor: c.bg,
        resizeToAvoidBottomInset: true,
        body: ToastHost(
          bottom: barHeight + 10,
          child: Stack(
            children: [
              Positioned(
                left: sideWidth,
                top: 0,
                right: padding.right,
                bottom: barHeight,
                child: _TabMedia(
                  landscape: true,
                  contentBottom: 0,
                  child: _tabs(),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: barHeight,
                width: sideWidth,
                child: sidebar,
              ),
              if (barVisible)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: barHeight,
                  child: TabletBarSurface(
                    color: tabletChromeColor(c),
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: padding.left,
                        right: padding.right,
                        bottom: padding.bottom,
                      ),
                      child: _tabletBar(context),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 本机播放用 PC 式三段播放栏；遥控电脑或投送时沿用对应的播放条，居中放在栏里。
  Widget _tabletBar(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.lanCast]),
    builder: (context, _) {
      final casting = widget.lanCast?.active != null;
      final device = ConnectedDevice.of(context);
      final remote = device.remoteMode && !casting;
      final chooseControls = _controlPicker(device, casting);
      void open() => unawaited(_openPlayer(context));
      void queue() => showQueue(context, PlayerScope.read(context));
      if (!remote && !casting) {
        return TabletPlayerBar(
          options: _playerOptions,
          onOpen: open,
          onQueue: queue,
          onChooseControls: chooseControls,
          onBrowse: () => _selectFromSidebar(1),
          lyrics: widget.lyrics,
        );
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: remote
                ? RemoteMiniPlayer(
                    remote: widget.remote,
                    onOpen: _showDevices,
                    onChooseControls: chooseControls,
                  )
                : MiniPlayer(
                    onOpen: open,
                    cast: widget.lanCast,
                    lyrics: widget.lyrics,
                    onQueue: null,
                  ),
          ),
        ),
      );
    },
  );
}

/// 侧边菜单打开时外壳跟着右移 24 px；内容单独成层，移动时不重画。
class _MenuPush extends StatelessWidget {
  const _MenuPush({required this.progress, required this.child});
  final ValueNotifier<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: progress,
    builder: (context, t, child) =>
        Transform.translate(offset: Offset(24 * t, 0), child: child),
    child: RepaintBoundary(child: child),
  );
}

/// 手机播放条与遥控播放条互换：新的从下方略微翻起，旧的向反方向沉下淡出。
/// 方向跟着模式走，进入遥控时向上翻，回到手机时向下翻。
class _MiniSwap extends StatelessWidget {
  const _MiniSwap({required this.remote, required this.child});
  final bool remote;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.slow),
    reverseDuration: Motion.of(context, Motion.medium),
    switchInCurve: Motion.emphasized,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, animation) {
      final incoming = child.key == ValueKey(remote ? 'remote' : 'local');
      // 进场的从 dir 方向来，退场的往 -dir 方向去（退场动画是反向播放的）。
      final dir = (remote ? 1.0 : -1.0) * (incoming ? 1 : -1);
      return AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final t = animation.value;
          return Opacity(
            opacity: Curves.easeOut.transform(t),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, .0012)
                ..translateByDouble(0, (1 - t) * 14 * dir, 0, 1)
                ..rotateX((1 - t) * .5 * dir)
                ..scaleByDouble(.94 + .06 * t, .94 + .06 * t, 1, 1),
              child: IgnorePointer(
                ignoring: animation.status == AnimationStatus.reverse,
                child: child,
              ),
            ),
          );
        },
      );
    },
    child: child,
  );
}

/// 按「设置 → 外观 → 自定义背景 → 显示在」给标签页铺背景。
/// 只有它订阅背景，换图、拖滑块时外壳其余部分不必重建。
class _TabBackdrop extends StatelessWidget {
  const _TabBackdrop({required this.tab, required this.child});
  final int tab;
  final Widget child;

  @override
  Widget build(BuildContext context) => PageBackdrop(
    data: BackgroundScope.maybeOf(context)?.forTab(tab),
    child: child,
  );
}

/// 只有它订阅播放器，换歌时外壳其余部分不必重建。
class _PlayerTint extends StatelessWidget {
  const _PlayerTint({required this.child});
  final Widget child;

  static final _idle = Listenable.merge(const []);

  @override
  Widget build(BuildContext context) {
    final device = ConnectedDevice.of(context);
    final remote = device.remoteMode ? device.controller : null;
    final localHue = remote == null
        ? PlayerScope.of(context).track?.cover.hue ?? 232.0
        : 232.0;
    // 两种模式保持同一棵树，切换遥控模式时各页状态（曲库来源、滚动位置）不丢。
    return ListenableBuilder(
      listenable: remote ?? _idle,
      builder: (context, _) => AnimatedCoverTint(
        hue: switch (remote?.connectedPlayback) {
          final now? => pcCover(now).hue,
          null => remote == null ? localHue : 232,
        },
        child: child,
      ),
    );
  }
}

class _TabPane extends StatefulWidget {
  const _TabPane({super.key, required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_TabPane> createState() => _TabPaneState();
}

class _TabPaneState extends State<_TabPane>
    with SingleTickerProviderStateMixin {
  // 淡入从点按后几乎立刻开始、平缓落定，旧页在头三分之一内淡出；
  // 中间不留空白，新页也不会最后一下子跳出来。
  static const _enter = Duration(milliseconds: 300);
  static const _exit = Duration(milliseconds: 140);

  late final _c = AnimationController(
    vsync: this,
    duration: _enter,
    reverseDuration: _exit,
    value: 0,
  )..addStatusListener(_status);
  late final _v = CurvedAnimation(
    parent: _c,
    curve: const Interval(.1, 1, curve: Curves.easeOut),
    reverseCurve: Motion.exit,
  );

  /// 完全淡出后才离场，离场的页不参与绘制。
  late bool _hidden = !widget.active;

  void _status(AnimationStatus status) {
    final hidden = status.isDismissed && !widget.active;
    if (hidden != _hidden) setState(() => _hidden = hidden);
  }

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.forward();
  }

  @override
  void didUpdateWidget(_TabPane old) {
    super.didUpdateWidget(old);
    if (widget.active == old.active) return;
    if (widget.active) _hidden = false;
    if (Motion.reduced(context)) {
      _c.value = widget.active ? 1 : 0;
    } else {
      // 跟随「减弱动画」，和其余界面同一节奏。
      _c
        ..duration = Motion.of(context, _enter)
        ..reverseDuration = Motion.of(context, _exit);
      widget.active ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _v.dispose();
    _c.dispose();
    super.dispose();
  }

  // 每帧只改透明度和位移两个合成层属性：子树不重建、不重排、不重画。
  @override
  Widget build(BuildContext context) => Offstage(
    offstage: _hidden,
    child: IgnorePointer(
      ignoring: !widget.active,
      child: FadeTransition(
        opacity: _v,
        child: MotionTransform.slideY(
          progress: _v,
          map: (value) => 10 * (1 - value),
          child: TickerMode(
            enabled: widget.active,
            child: RepaintBoundary(child: widget.child),
          ),
        ),
      ),
    ),
  );
}

/// 标签页拿到的 MediaQuery：底部留出底栏，横屏时去掉键盘内缩。
/// 单独成一层，键盘升降只重建这里，标签页本身是缓存的子树。
class _TabMedia extends StatelessWidget {
  const _TabMedia({
    required this.landscape,
    required this.contentBottom,
    required this.child,
  });

  final bool landscape;
  final double contentBottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq
          .removeViewInsets(removeBottom: landscape)
          .copyWith(
            padding: mq.padding.copyWith(
              left: landscape ? 0 : null,
              right: landscape ? 0 : null,
              bottom: contentBottom,
            ),
          ),
      child: child,
    );
  }
}
