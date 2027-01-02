import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/echo_wordmark.dart';
import '../../design/echo_switch.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_screens.dart';
import '../connect/hub/hub_models.dart';
import '../connect/hub/hub_sheets.dart' show showPairingSheet;
import '../connect/hub/link_directory.dart';
import '../connect/hub/link_hub_services.dart' show linkAddLabel;
import '../listening/listening_page.dart';
import '../player/player_controller.dart';
import '../player/player_options.dart';
import '../player/sleep_timer_sheet.dart';
import '../plugins/plugin_controller.dart';
import '../settings/equalizer_presets.dart';
import '../settings/output_info.dart';
import '../settings/settings_catalog.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_routes.dart';
import '../settings/theme_preference.dart';
import 'side_menu_route.dart';

/// 侧边菜单用到的服务；为空的入口不显示。
class SideMenuServices {
  const SideMenuServices({
    required this.playerOptions,
    this.broadcasts,
    this.listening,
    this.trackCount,
    this.devices,
    this.onOpenLink,
    this.onOpenSettings,
    this.onSearch,
    this.searchIncludesMusic = false,
    this.progress,
  });

  /// 睡眠定时与播放页共用的选项，第一次用到时由外壳创建。
  final PlayerOptions Function() playerOptions;
  final BroadcastLibrary? broadcasts;
  final ListeningRooms? listening;

  /// 本机曲目数，显示在顶部。
  final Future<int?> Function()? trackCount;

  /// Echo Link 设备目录：顶部列出电脑，点一下连接或切换。
  final LinkDirectory? devices;

  /// 「管理」与已连接的电脑：切到互联标签。
  final VoidCallback? onOpenLink;

  /// 「设置」：切到设置标签。
  final VoidCallback? onOpenSettings;

  /// 顶部的全局搜索框：菜单收起后在 [NavigatorState]（首页所在的标签栈）里打开搜索页。
  final void Function(NavigatorState pages)? onSearch;
  final bool searchIncludesMusic;

  /// 菜单露出的比例，外壳据此让首页跟着轻微右移。
  final ValueNotifier<double>? progress;
}

/// 从首页打开侧边菜单。菜单里的页面推入 [origin] 所在的标签导航栈，返回后回到首页。
///
/// 右滑跟手打开时由 `SideMenuSwipe` 传入 [from]、[velocity]（面板宽度每秒）和预览里
/// 那份菜单的 [menuKey]，菜单连同状态移进路由，从松手处接着滑开。
void showSideMenu(
  BuildContext origin,
  SideMenuServices services, {
  Key? menuKey,
  double? from,
  double velocity = 0,
}) {
  final pages = Navigator.of(origin);
  Navigator.of(origin, rootNavigator: true).push(
    SideMenuRoute(
      label: origin.l10n.menu,
      duration: Motion.of(origin, const Duration(milliseconds: 460)),
      reverseDuration: Motion.of(origin, const Duration(milliseconds: 260)),
      progress: services.progress,
      startAt: from,
      startVelocity: velocity,
      builder: (_) => SideMenu(key: menuKey, services: services, pages: pages),
    ),
  );
}

class SideMenu extends StatefulWidget {
  const SideMenu({super.key, required this.services, required this.pages});

  final SideMenuServices services;

  /// 菜单项打开的页面推在这个导航栈里。
  final NavigatorState pages;

  @override
  State<SideMenu> createState() => _SideMenuState();
}

class _SideMenuState extends State<SideMenu>
    with SingleTickerProviderStateMixin {
  /// 各行入场：随面板滑入时从左侧依次跟上，只在打开时播放一次；
  /// 收起和拖动时整块面板一起移动，行不再重播。
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  late final Future<int?>? _count = widget.services.trackCount?.call();
  late final PlayerOptions _options = widget.services.playerOptions();

  /// 打开菜单时若没连着电脑就搜一轮局域网，收起时停下。
  bool _scanning = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entrance.status != AnimationStatus.dismissed) return;
    if (Motion.of(context, Motion.slow) == Duration.zero) {
      _entrance.value = 1;
    } else {
      _entrance.forward();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.services.devices case final dir? when dir.connected == null) {
      dir.rescan();
      _scanning = true;
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    if (_scanning) widget.services.devices?.pause();
    super.dispose();
  }

  /// 收起菜单后切到外壳的某个标签。
  void _switchTab(VoidCallback? select) {
    Navigator.of(context).pop();
    select?.call();
  }

  /// 点设备：可连接的直接连上（同一时间只连一台，会换掉当前电脑），新设备走配对，
  /// 已连接的进互联页。提示显示在首页上，菜单收起后也看得到。
  Future<void> _pickDevice(LinkPeer peer) async {
    final dir = widget.services.devices!;
    switch (peer.state) {
      case PeerState.connected:
        _switchTab(widget.services.onOpenLink);
      case PeerState.discovered:
        await showPairingSheet(context, peer, dir);
      case PeerState.available:
        final toast = widget.pages.context;
        final result = await dir.connect(peer.id);
        if (result == LinkAddResult.needsPairing) {
          if (mounted) await showPairingSheet(context, peer, dir);
        } else if (toast.mounted) {
          if (linkAddLabel(toast, result, peer.name) case final message?) {
            showEchoToast(toast, message);
          }
        }
      case PeerState.connecting || PeerState.pairing || PeerState.offline:
        return;
    }
  }

  /// 先收起菜单，再在标签里推入页面。
  void _push(WidgetBuilder page) {
    Navigator.of(context).pop();
    widget.pages.push(CupertinoPageRoute<void>(builder: page));
  }

  void _settings(String pageId) {
    Navigator.of(context).pop();
    pushSettingsPage(widget.pages, pageId);
  }

  Future<void> _pickLanguage(SettingsController s) async {
    final l10n = context.l10n;
    final picked = await showChoiceSheet(
      context,
      title: l10n.language,
      options: [
        (systemLanguage, null),
        for (final locale in AppLocalizations.supportedLocales)
          (locale.toLanguageTag(), null),
      ],
      selected: s.text('language'),
      optionLabel: (v) => settingValueLabel(l10n, 'language', v),
    );
    if (picked != null) s.set('language', picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final plugins = PluginScope.maybeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final broadcasts = widget.services.broadcasts;
    final listening = widget.services.listening;
    final usb = kIsWeb || defaultTargetPlatform != TargetPlatform.iOS;

    var order = 0;
    Widget enter(Widget child) =>
        _Enter(controller: _entrance, index: order++, child: child);

    final listen = [
      if (broadcasts != null) ...[
        _Row(
          icon: Icons.sensors_rounded,
          label: l10n.radio,
          onTap: () => _push((_) => RadioScreen(library: broadcasts)),
        ),
        _Row(
          icon: Icons.podcasts_rounded,
          label: l10n.podcasts,
          onTap: () => _push((_) => PodcastScreen(library: broadcasts)),
        ),
      ],
      if (listening != null)
        _Row(
          icon: Icons.headphones_rounded,
          label: l10n.listenTitle,
          onTap: () => _push((_) => ListeningPage(service: listening)),
        ),
    ];

    final items = [
      enter(_Head(count: _count, reveal: _entrance)),
      if (c.springChime)
        enter(
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: SpringArt('greeting', night: 'night-greeting', height: 20),
          ),
        ),
      if (widget.services.onSearch case final search?)
        enter(
          _SearchEntry(
            includesMusic: widget.services.searchIncludesMusic,
            onTap: () {
              Navigator.of(context).pop();
              search(widget.pages);
            },
          ),
        ),
      if (_options.duo case final duo?)
        ListenableBuilder(
          listenable: duo,
          builder: (context, _) => duo.available
              ? _Row(
                  icon: Icons.devices_rounded,
                  label: l10n.duoLyrics,
                  onTap: () => _switchTab(duo.start),
                )
              : const SizedBox.shrink(),
        ),
      if (widget.services.devices case final dir?)
        enter(
          _Devices(
            directory: dir,
            onPick: _pickDevice,
            onManage: () => _switchTab(widget.services.onOpenLink),
          ),
        ),
      const SizedBox(height: 6),
      if (listen.isNotEmpty) ...[
        enter(_Label(l10n.sideMenuListen)),
        for (final row in listen) enter(row),
      ],
      enter(_Label(l10n.sideMenuPlayback)),
      if (usb) enter(const _UsbRow()),
      enter(
        _Row(
          icon: Icons.equalizer_rounded,
          label: l10n.equalizer,
          value: s.flag('eqOn') ? activeEqualizerLabel(s, l10n) : l10n.offShort,
          onTap: () => _settings('eq'),
        ),
      ),
      enter(
        ListenableBuilder(
          listenable: _options,
          builder: (context, _) => _Row(
            icon: Icons.bedtime_outlined,
            label: l10n.sleepTimer,
            value: sleepTimerLabel(l10n, _options.sleep),
            onTap: () => pickSleepTimer(context, _options),
          ),
        ),
      ),
      enter(
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 6),
          child: Container(height: 1, color: c.line),
        ),
      ),
      if (plugins != null && settingPageAvailable('plugins'))
        enter(
          _Row(
            icon: Icons.extension_outlined,
            label: l10n.plugins,
            value: plugins.plugins.isEmpty ? null : '${plugins.plugins.length}',
            onTap: () => _settings('plugins'),
          ),
        ),
      enter(
        _Row(
          icon: Icons.translate_rounded,
          label: l10n.language,
          value: settingValueLabel(l10n, 'language', s.text('language')),
          onTap: () => _pickLanguage(s),
        ),
      ),
      if (widget.services.onOpenSettings case final open?)
        enter(
          _Row(
            icon: Icons.settings_outlined,
            label: l10n.settings,
            onTap: () => _switchTab(open),
          ),
        ),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.bg,
        image: c.springChime
            ? DecorationImage(
                image: AssetImage(
                  springAsset(c.isDark ? 'silk-night' : 'plum-paper'),
                ),
                fit: BoxFit.fill,
              )
            : null,
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: c.dockShadow,
            blurRadius: 48,
            offset: const Offset(8, 0),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(28)),
        child: Material(
          type: MaterialType.transparency,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.only(top: pad.top + 20),
                sliver: SliverList.list(children: items),
              ),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(0, 24, 0, pad.bottom + 12),
                    child: enter(_Foot(onAbout: () => _settings('about'))),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 字标下的一条浅色搜索框，点开全局搜索。
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap, required this.includesMusic});
  final VoidCallback onTap;
  final bool includesMusic;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final hint = includesMusic
        ? context.l10n.globalSearchHint
        : context.l10n.searchSettingsAndActions;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: c.surface,
          child: PressHighlight(
            onTap: onTap,
            semanticLabel: hint,
            child: SizedBox(
              height: 36,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Icon(Icons.search_rounded, size: 17, color: c.fg3),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: c.fg3),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部：应用标识（字形方块、字标、本机曲目数）与明暗切换。
class _Head extends StatelessWidget {
  const _Head({required this.count, required this.reveal});
  final Future<int?>? count;

  /// 菜单入场进度：字标的声波随之扩散。
  final Animation<double> reveal;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 12, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 9),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    EchoWordmark(
                      color: c.springChime && !c.isDark ? c.accent! : c.fg,
                      height: 19,
                      reveal: reveal,
                    ),
                    if (c.springChime)
                      const Positioned(
                        top: -9,
                        left: -10,
                        child: SpringArt('star', width: 16),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                FutureBuilder(
                  future: count,
                  builder: (context, snapshot) => Text(
                    switch (snapshot.data) {
                      final count? => l10n.localTrackCount(count),
                      null => l10n.thisPhone,
                    },
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      letterSpacing: .2,
                      color: c.fg2,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (c.springChime) const SpringArt('menu', width: 106, height: 54),
          EchoIconButton(
            icon: c.isDark
                ? Icons.dark_mode_outlined
                : Icons.light_mode_outlined,
            iconSize: 21,
            color: c.fg2,
            label: c.isDark ? l10n.switchToLightTheme : l10n.switchToDarkTheme,
            onTap: () {
              if (s.flag('scheduledDark')) s.set('scheduledDark', false);
              s.set(
                ThemeChoice.key,
                (c.isDark ? ThemeChoice.light : ThemeChoice.dark).stored,
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 「设备」：Echo Link 电脑，最多三台，按已连接、可连接、离线排列。
/// 点可连接的电脑即切换过去；一台都没有时给出连接入口。
class _Devices extends StatefulWidget {
  const _Devices({
    required this.directory,
    required this.onPick,
    required this.onManage,
  });

  final LinkDirectory directory;
  final ValueChanged<LinkPeer> onPick;
  final VoidCallback onManage;

  @override
  State<_Devices> createState() => _DevicesState();
}

class _DevicesState extends State<_Devices> {
  /// 能用的电脑（已连接、连接中、可连接）排前面，其次新发现的，离线的最后。
  /// 同一档里按首次出现的先后排：在两台电脑之间切换时行不会跳动，只换右侧状态。
  final _seen = <String>[];

  static IconData _icon(String kind) => switch (kind) {
    'laptop' => Icons.laptop_mac_rounded,
    'phone' => Icons.tablet_android_rounded,
    _ => Icons.desktop_windows_rounded,
  };

  static int _rank(PeerState state) => switch (state) {
    PeerState.connected ||
    PeerState.connecting ||
    PeerState.available ||
    PeerState.pairing => 0,
    PeerState.discovered => 1,
    PeerState.offline => 2,
  };

  List<LinkPeer> _stable(List<LinkPeer> peers) {
    for (final p in peers) {
      if (!_seen.contains(p.id)) _seen.add(p.id);
    }
    int seen(LinkPeer p) => _seen.indexOf(p.id);
    final sorted = [...peers]
      ..sort((a, b) {
        final rank = _rank(a.state).compareTo(_rank(b.state));
        return rank != 0 ? rank : seen(a).compareTo(seen(b));
      });
    return sorted.take(3).toList();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.directory,
    builder: (context, _) {
      final l10n = context.l10n;
      final c = EchoColors.of(context);
      final peers = _stable(widget.directory.peers);
      Widget state(LinkPeer p) => switch (p.state) {
        PeerState.connected => Icon(Icons.check_rounded, size: 20, color: c.fg),
        PeerState.connecting || PeerState.pairing => SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.fg2),
        ),
        PeerState.available => _Hint(l10n.connect),
        PeerState.discovered => _Hint(l10n.pair),
        PeerState.offline => _Hint(l10n.offline),
      };
      // 搜到新设备、设备消失时整块高度平滑伸缩。
      return AnimatedSize(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.emphasized,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Label(
              l10n.devices,
              action: l10n.sideMenuManage,
              onAction: widget.onManage,
            ),
            if (peers.isEmpty)
              _Row(
                icon: Icons.add_link_rounded,
                label: l10n.connectEchoLink,
                onTap: widget.onManage,
              )
            else
              for (final p in peers)
                _Row(
                  key: ValueKey(p.id),
                  icon: _icon(p.kind),
                  label: p.name,
                  sub: p.state == PeerState.connected ? l10n.connected : null,
                  trailing: Swap(
                    pop: true,
                    child: KeyedSubtree(
                      key: ValueKey(p.state),
                      child: state(p),
                    ),
                  ),
                  dim: p.state == PeerState.offline,
                  onTap: p.state == PeerState.offline
                      ? null
                      : () => widget.onPick(p),
                ),
          ],
        ),
      );
    },
  );
}

/// 行入场：在共享控制器上按序占一个时间片，从左侧 24 px 处淡入滑到位，
/// 方向与面板滑入一致，看起来像被面板带出来。
class _Enter extends StatelessWidget {
  const _Enter({
    required this.controller,
    required this.index,
    required this.child,
  });

  final Animation<double> controller;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = index.clamp(0, 14) * .035;
    final v = controller.drive(
      CurveTween(
        curve: Interval(
          start,
          (start + .5).clamp(0, 1),
          curve: Motion.emphasized,
        ),
      ),
    );
    return FadeTransition(
      opacity: v,
      child: AnimatedBuilder(
        animation: v,
        builder: (context, child) => Transform.translate(
          offset: Offset(-24 * (1 - v.value), 0),
          child: child,
        ),
        child: child,
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 13, color: EchoColors.of(context).fg3),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.action, this.onAction});
  final String text;

  /// 右侧的小字入口，例如「管理」。
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.2,
      color: c.fg3,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 12, 4),
      child: Row(
        children: [
          Expanded(child: Text(text, style: style)),
          if (action case final action?)
            Semantics(
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onAction,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        action,
                        style: style.copyWith(
                          letterSpacing: 0,
                          fontWeight: FontWeight.w500,
                          color: c.fg2,
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 16, color: c.fg2),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.value,
    this.sub,
    this.trailing,
    this.dim = false,
  });

  final IconData icon;
  final String label;

  /// 为空时整行变淡、不可点，例如离线的电脑。
  final VoidCallback? onTap;

  /// 右侧的当前状态，没有就不显示。
  final String? value;

  /// 标签下的一行小字，例如独占中的解码器。
  final String? sub;

  /// 代替 [value] 的右侧控件，例如开关。
  final Widget? trailing;

  /// 变淡显示，例如离线的电脑；状态变化时淡入淡出。
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: PressHighlight(
          onTap: onTap,
          semanticLabel: value == null ? label : '$label, $value',
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: c.fg2),
                  const SizedBox(width: 14),
                  Expanded(
                    // 副标题出现或消失时行高平滑伸缩，例如打开 USB 独占后显示解码器。
                    child: AnimatedSize(
                      duration: Motion.of(context, Motion.medium),
                      curve: Motion.emphasized,
                      alignment: Alignment.topLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: c.fg,
                            ),
                          ),
                          if (sub case final sub?)
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: c.fg3),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (trailing case final trailing?)
                    trailing
                  else if (value case final value?)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      // 选完睡眠定时、语言等，新值淡入替换旧值。
                      child: Swap(
                        alignment: Alignment.centerRight,
                        child: Text(
                          value,
                          key: ValueKey(value),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: c.fg3),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return AnimatedOpacity(
      opacity: dim ? .45 : 1,
      duration: Motion.of(context, Motion.medium),
      child: row,
    );
  }
}

/// USB 独占：常用开关直接放在菜单里，点整行即切换。
/// 独占中在标签下显示正在输出的解码器；需要授权时改为提示，点行请求授权。
class _UsbRow extends StatelessWidget {
  const _UsbRow();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final player = PlayerScope.of(context);
    final output = OutputInfo.of(context);
    final on = player.isNative ? player.exclusive : s.flag('usbExclusive');
    void set(bool v) =>
        player.isNative ? player.setExclusive(v) : s.set('usbExclusive', v);
    final needsAccess = on && output.needsPermission;
    return _Row(
      icon: Icons.usb_rounded,
      label: l10n.usbExclusive,
      sub: needsAccess
          ? l10n.grantUsbAccess
          : on && player.isNative
          ? player.outputLabel(l10n)
          : null,
      onTap: needsAccess ? player.requestUsbAccess : () => set(!on),
      trailing: EchoSwitch(
        value: on,
        compact: true,
        activeColor: EchoColors.of(context).fg,
        onChanged: set,
      ),
    );
  }
}

class _Foot extends StatelessWidget {
  const _Foot({required this.onAbout});
  final VoidCallback onAbout;

  static const _version = String.fromEnvironment('FLUTTER_BUILD_NAME');

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(fontSize: 12.5, color: c.fg3);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: OverflowBar(
        alignment: _version.isEmpty
            ? MainAxisAlignment.end
            : MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.end,
        children: [
          if (_version.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text('ECHO $_version', style: style),
            ),
          TextButton(
            onPressed: onAbout,
            style: TextButton.styleFrom(foregroundColor: c.fg3),
            child: Text(context.l10n.aboutPageTitle, style: style),
          ),
        ],
      ),
    );
  }
}
