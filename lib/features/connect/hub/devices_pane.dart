import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart' show AppPermissions;
import 'package:material_ui/material_ui.dart';

import '../../../design/adaptive_layout.dart';
import '../../../design/colors.dart';
import '../../../design/cover_art.dart';
import '../../../design/echo_switch.dart';
import '../../../design/motion.dart';
import '../../../design/pressable.dart';
import '../../../design/stagger.dart';
import '../../../design/swap.dart';
import '../../../design/toast.dart';
import '../../../design/visual_ticks.dart';
import '../../player/lan_cast_controls.dart';
import '../../player/player_controller.dart';
import '../../settings/settings_controller.dart';
import '../phone_handoff.dart';
import '../remote_controller.dart';
import '../remote_mini_player.dart';
import 'cast_outputs.dart';
import 'hub_models.dart';
import 'hub_sheets.dart';
import 'hub_widgets.dart';
import 'link_device_page.dart';
import 'link_directory.dart';
import 'link_established.dart';
import 'link_hub_services.dart';
import '../../../l10n/localization.dart';
import '../../../design/glass.dart';

/// 「设备」分页：自动发现的 Echo Link 设备、播放输出（DLNA / Chromecast）、这台手机的共享。
class DevicesPane extends StatefulWidget {
  const DevicesPane({
    super.key,
    this.data,
    required this.directory,
    required this.remote,
    this.services = const LinkHubServices(),
  });

  /// 样例输出列表；正式版为 null，输出来自 [LinkHubServices.cast]。
  final HubSnapshot? data;
  final LinkDirectory directory;
  final RemoteController remote;
  final LinkHubServices services;

  @override
  State<DevicesPane> createState() => _DevicesPaneState();
}

class _DevicesPaneState extends State<DevicesPane> {
  static const _settle = Duration(milliseconds: 360);

  LinkDirectory get _dir => widget.directory;
  CastOutputs? get _cast => widget.services.cast;
  PlayerController? get _phone => widget.services.phone ?? _cast?.player;
  String _output = 'local';
  bool _sampleShare = true;
  bool _visible = false;
  bool _searching = false;
  Timer? _visibilityChange;
  VoidCallback? _stopCastDiscovery;

  /// 上一帧已连接的设备。首帧只记下，之后换成另一台（或从未连接到连上）时播连接动画。
  String? _seenConnected;
  bool _primed = false;

  /// 正在播连接动画的设备；播完换成正式卡片。
  String? _celebrating;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 离屏（切到其他标签或推入子页）时停止局域网搜索，回到前台再搜。
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    // 回到前台马上搜（页面这时还没淡入）；切走时等淡出走完再停，
    // 否则卡片文案和高度在淡出的那几帧里跳一下。
    _visibilityChange?.cancel();
    _visibilityChange = Timer(visible ? Duration.zero : _settle, () {
      if (!mounted || _visible != visible) return;
      _searching = visible;
      if (visible) {
        // 已连着电脑也搜：其他电脑一直列在下面，点一下就切换。
        _dir.rescan(requestPermission: !_dir.permissionRequired);
        _stopCastDiscovery ??= _cast?.startDiscovery();
      } else {
        _dir.pause();
        _stopCastDiscovery?.call();
        _stopCastDiscovery = null;
      }
    });
  }

  @override
  void dispose() {
    _visibilityChange?.cancel();
    if (_searching) _dir.pause();
    _stopCastDiscovery?.call();
    super.dispose();
  }

  /// 配对弹层连上后直接收起，连接动画由上面的设备卡片来播。
  Future<void> _pair(LinkPeer peer) async {
    await showPairingSheet(context, peer, _dir, celebrate: false);
  }

  /// 记下本帧已连接的设备；有新设备连上且页面在前台时开始连接动画。
  void _watchConnection(LinkPeer? hero) {
    final id = hero?.state == PeerState.connected ? hero!.id : null;
    if (!_primed) {
      _primed = true;
      _seenConnected = id;
      return;
    }
    if (id == _seenConnected) return;
    _seenConnected = id;
    if (id == null) {
      _celebrating = null;
    } else if (_visible && !Motion.reduced(context)) {
      _celebrating = id;
    }
  }

  /// 点一下：已配对或免配对的直接连接；离线的已保存电脑也试一次（发现被屏蔽时仍可能连得上）；
  /// 需要授权的新电脑打开配对。
  Future<void> _tap(LinkPeer peer) => switch (peer.state) {
    PeerState.discovered => _pair(peer),
    PeerState.available || PeerState.offline => _connect(peer),
    _ => Future.value(),
  };

  Future<void> _connect(LinkPeer peer) async {
    final result = await _dir.connect(peer.id);
    if (!mounted || result == LinkAddResult.superseded) return;
    // 连接时会暂停搜索；页面还在前台就接着搜，其他电脑留在列表里。
    if (_visible) _dir.rescan();
    if (result == LinkAddResult.needsPairing) {
      unawaited(_pair(peer));
    } else if (result == LinkAddResult.unreachable) {
      final l10n = context.l10n;
      showEchoToast(
        context,
        l10n.deviceUnreachable(peer.name),
        icon: linkPeerIcon(peer.kind),
        detail: widget.remote.errorLabel(l10n) ?? l10n.remoteReadFailed,
      );
    } else if (linkAddLabel(context, result, peer.name) case final message?) {
      showEchoToast(context, message);
    }
  }

  /// 这里只列能接管手机播放的输出。电脑遥控由上方设备卡片单独管理。
  List<CastTarget> _targets() {
    final cast = _cast;
    final fixed = widget.data?.castTargets ?? const <CastTarget>[];
    return [
      if (cast == null && _phone == null)
        ...fixed.where((t) => t.id == 'local')
      else
        CastTarget(
          id: 'local',
          name: context.l10n.thisPhone,
          protocol: context.l10n.localOutput,
          icon: Icons.smartphone_rounded,
        ),
      if (cast == null)
        ...fixed.where((t) => t.id != 'local')
      else
        for (final r in cast.devices)
          CastTarget(
            id: 'cast:${r.id}',
            name: r.name,
            protocol: r.kind == 'chromecast' ? 'Chromecast' : 'DLNA',
            icon: r.kind == 'chromecast'
                ? Icons.cast_rounded
                : Icons.speaker_group_rounded,
            detail: [r.model, r.host].nonNulls.join(' · '),
          ),
    ];
  }

  Future<void> _pick(CastTarget t) async {
    final cast = _cast;
    final l10n = context.l10n;
    if (t.id.startsWith('cast:') && cast != null) {
      final renderer = cast.devices.where((r) => 'cast:${r.id}' == t.id);
      if (renderer.isEmpty || cast.busy) return;
      final error = await cast.castTo(renderer.first);
      if (!mounted) return;
      showEchoToast(
        context,
        error == null
            ? l10n.outputSwitched(t.name)
            : castErrorLabel(context, error, t.name),
      );
      return;
    }
    final stoppingCast = cast?.active != null;
    if (stoppingCast) {
      try {
        await cast!.stop();
      } on Exception {
        if (mounted) showEchoToast(context, l10n.linkFailure);
        return;
      }
    }
    if (!mounted) return;
    final wasRemote = widget.remote.remoteMode;
    widget.remote.setRemoteMode(false);
    setState(() => _output = t.id);
    showEchoToast(
      context,
      wasRemote && !stoppingCast && t.id == 'local'
          ? l10n.controlPhoneOnly
          : l10n.outputSwitched(t.name),
    );
  }

  String _selected(List<CastTarget> targets) {
    if (_cast?.active case final active?) return 'cast:${active.renderer.id}';
    if (_output.startsWith('cast:') || !targets.any((t) => t.id == _output)) {
      return 'local';
    }
    return _output;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_dir, widget.remote, _cast, _phone]),
    builder: (context, _) {
      final c = EchoColors.of(context);
      final l10n = context.l10n;
      final peers = _dir.peers;
      final hero = peers
          .where(
            (p) =>
                p.state == PeerState.connected ||
                p.state == PeerState.connecting,
          )
          .firstOrNull;
      final others = peers.where((p) => p != hero).toList();
      _watchConnection(hero);
      final targets = _targets();
      _output = _selected(targets);
      final cast = _cast;
      final casting = cast?.active;
      final handoff = casting == null
          ? PhoneHandoff.capture(widget.remote, _phone)
          : null;
      return LandscapeColumns(
        start: [
          StaggerIn(
            order: 0,
            child: HubSection(
              title: 'Echo Link',
              top: 8,
              trailing: _ScanStatus(
                scanning: _dir.scanning,
                onRescan: () => _dir.rescan(requestPermission: true),
              ),
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.medium),
                switchInCurve: Motion.emphasized,
                switchOutCurve: Motion.exit,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...previous, ?current],
                ),
                child: switch (hero) {
                  LinkPeer(state: PeerState.connected, :final id)
                      when id == _celebrating =>
                    _EstablishedCard(
                      key: ValueKey('linked-$id'),
                      peer: hero,
                      onFinished: () {
                        if (mounted && _celebrating == id) {
                          setState(() => _celebrating = null);
                        }
                      },
                    ),
                  LinkPeer(state: PeerState.connected) => _LinkHero(
                    key: ValueKey('hero-${hero.id}'),
                    peer: hero,
                    directory: _dir,
                    remote: widget.remote,
                    services: widget.services,
                  ),
                  final LinkPeer p => _HeroPlaceholder(
                    key: ValueKey('connecting-${p.id}'),
                    icon: linkPeerIcon(p.kind),
                    title: l10n.connectingToDevice(p.name),
                    subtitle: p.address ?? '',
                    busy: true,
                  ),
                  null when _dir.permissionRequired => _HeroPlaceholder(
                    key: const ValueKey('permission'),
                    icon: Icons.wifi_rounded,
                    title: l10n.permissionNeeded,
                    subtitle: l10n.castLocalNetworkPermission,
                    busy: false,
                  ),
                  null => _HeroPlaceholder(
                    key: const ValueKey('empty'),
                    icon: Icons.wifi_find_rounded,
                    title: _dir.scanning
                        ? l10n.searchingNearbyEcho
                        : l10n.noConnectedComputer,
                    subtitle: peers.any((p) => p.state == PeerState.available)
                        ? l10n.pairingReconnectDetail
                        : l10n.wifiDiscoveryDetail,
                    busy: _dir.scanning,
                  ),
                },
              ),
            ),
          ),
          StaggerIn(
            order: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: AnimatedSize(
                duration: Motion.of(context, Motion.medium),
                curve: Motion.emphasized,
                alignment: Alignment.topCenter,
                child: HubCard(
                  children: [
                    if (_dir.permissionRequired)
                      HubRow(
                        leading: HubIconTile(icon: Icons.settings_rounded),
                        title: l10n.openAppPermissionSettings,
                        subtitle: l10n.hubLocalNetwork,
                        onTap: const AppPermissions().openSettings,
                      ),
                    for (final peer in others)
                      StaggerIn(
                        key: ValueKey('peer-${peer.id}'),
                        order: 0,
                        child: _PeerRow(peer: peer, onTap: () => _tap(peer)),
                      ),
                    HubRow(
                      leading: HubIconTile(
                        icon: Icons.add_rounded,
                        color: c.fg2,
                      ),
                      title: l10n.pairManually,
                      subtitle: l10n.manualAddressDetail,
                      subtitleColor: c.fg3,
                      onTap: () => showAddLinkSheet(context, _dir),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        end: [
          if (casting != null && cast != null)
            StaggerIn(
              order: 2,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                child: LanCastControls(cast: cast, session: casting),
              ),
            ),
          if (targets.isNotEmpty || handoff != null)
            StaggerIn(
              order: 2,
              child: Builder(
                builder: (context) => HubSection(
                  title: l10n.playTo,
                  // 并排时和左栏的 Echo Link 标题齐平。
                  top: casting == null && LandscapeColumns.besideOf(context)
                      ? 8
                      : 28,
                  trailing: cast == null
                      ? null
                      : _ScanStatus(
                          scanning: cast.scanning,
                          label: l10n.castSearching,
                          onRescan: cast.permissionRequired
                              ? () async {
                                  await requestCastNetworkAccess(context, cast);
                                  if (mounted && _visible) _dir.rescan();
                                }
                              : cast.scan,
                        ),
                  footer: cast == null
                      ? (_phone == null ? l10n.castOutputsFooter : null)
                      : cast.permissionRequired
                      ? l10n.castLocalNetworkPermission
                      : cast.devices.isEmpty && !cast.scanning
                      ? '${l10n.castNoRenderers}。${l10n.castOutputsFooter}'
                      : l10n.castOutputsFooter,
                  child: HubCard(
                    children: [
                      if (handoff != null)
                        HubRow(
                          key: const ValueKey('cast-current-to-pc'),
                          leading: const _SelectTile(
                            icon: Icons.send_rounded,
                            on: false,
                          ),
                          title: l10n.castCurrentToPc(handoff.device.name),
                          subtitle: _phone!.track!.title,
                          trailing: widget.remote.sendingHandoff
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                  ),
                                )
                              : Icon(Icons.chevron_right_rounded, color: c.fg2),
                          onTap:
                              widget.remote.sendingHandoff || cast?.busy == true
                              ? null
                              : () => handoff.send(context),
                        ),
                      for (final t in targets)
                        HubRow(
                          key: ValueKey(t.id),
                          leading: _SelectTile(
                            icon: t.icon,
                            on: _output == t.id,
                          ),
                          title: t.name,
                          subtitle: [t.protocol, ?t.detail].join(' · '),
                          trailing:
                              cast?.busy == true && t.id.startsWith('cast:')
                              ? SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: c.fg2,
                                  ),
                                )
                              : AnimatedScale(
                                  scale: _output == t.id ? 1 : 0,
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOutBack,
                                  child: Icon(
                                    Icons.check_rounded,
                                    color: c.fg,
                                    size: 22,
                                  ),
                                ),
                          onTap:
                              cast?.busy == true ||
                                  widget.remote.sendingHandoff ||
                                  (_output == t.id && !widget.remote.remoteMode)
                              ? null
                              : () => _pick(t),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          StaggerIn(order: 3, child: _phoneSection(context)),
        ],
      );
    },
  );

  /// 这台手机：共享曲库给已连接的电脑、一起听歌入口。
  Widget _phoneSection(BuildContext context) {
    final l10n = context.l10n;
    final services = widget.services;
    final real = widget.remote.companion != null || services.library != null;
    final actions = LinkDeviceActions(context, widget.remote, services);
    final sharing = actions.sharing;
    return HubSection(
      title: l10n.thisPhone,
      footer: l10n.linkPhoneServicesFooter,
      child: HubCard(
        children: [
          if (sharing != null)
            PhoneShareRow(sharing: sharing)
          else if (real)
            _ToggleRow(
              icon: Icons.library_music_rounded,
              title: l10n.linkSharePhone,
              subtitle: l10n.linkShareNeedsComputer,
              value: false,
              onChanged: null,
            )
          else
            _ToggleRow(
              icon: Icons.library_music_rounded,
              title: l10n.linkSharePhone,
              subtitle: l10n.linkSharePhoneDetail,
              value: _sampleShare,
              onChanged: (v) => setState(() => _sampleShare = v),
            ),
          if (services.library != null)
            HubRow(
              leading: const HubIconTile(
                icon: Icons.download_for_offline_outlined,
              ),
              title: l10n.offlineCenterTitle,
              trailing: const Icon(Icons.chevron_right_rounded, size: 22),
              onTap: actions.openOffline,
            ),
          if (services.wifiTransfer != null)
            HubRow(
              leading: const HubIconTile(icon: Icons.wifi_rounded),
              title: l10n.wifiReceiveTitle,
              trailing: const Icon(Icons.chevron_right_rounded, size: 22),
              onTap: actions.openWifiTransfer,
            ),
          if (services.listening != null)
            HubRow(
              leading: const HubIconTile(icon: Icons.headphones_rounded),
              title: l10n.listenTitle,
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: EchoColors.of(context).fg3,
              ),
              onTap: actions.openListening,
            ),
        ],
      ),
    );
  }
}

/// 共享手机曲库开关：按会话里的共享状态显示，切换时调用 Echo Link 注册或注销。
class PhoneShareRow extends StatefulWidget {
  const PhoneShareRow({super.key, required this.sharing});
  final LinkPhoneLibrary sharing;

  @override
  State<PhoneShareRow> createState() => _PhoneShareRowState();
}

class _PhoneShareRowState extends State<PhoneShareRow> {
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    final name = SettingsScope.of(context).text('deviceName');
    setState(() => _busy = true);
    try {
      if (on) {
        await widget.sharing.start(name: name);
      } else {
        await widget.sharing.stop();
      }
    } on Object {
      if (mounted) showEchoToast(context, context.l10n.linkFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<PhoneLibraryState>(
    stream: widget.sharing.states,
    builder: (context, _) {
      final l10n = context.l10n;
      final state = widget.sharing.state;
      final on =
          state == PhoneLibraryState.sharing ||
          state == PhoneLibraryState.needsAddress ||
          state == PhoneLibraryState.checkingAddress ||
          state == PhoneLibraryState.reconnecting;
      return _ToggleRow(
        icon: Icons.library_music_rounded,
        title: l10n.linkSharePhone,
        subtitle: switch (state) {
          PhoneLibraryState.failed => l10n.linkFailure,
          PhoneLibraryState.needsAddress => l10n.linkShareAddressNeeded,
          PhoneLibraryState.checkingAddress ||
          PhoneLibraryState.reconnecting => l10n.linkShareAddressChecking,
          PhoneLibraryState.sharing => l10n.linkSharingOn,
          _ => l10n.linkSharePhoneDetail,
        },
        value: on,
        onChanged: _busy ? null : _toggle,
      );
    },
  );
}

/// 一台电脑：整行点一下即连接或配对。右侧只放一个浅色文字状态，不放按钮。
class _PeerRow extends StatelessWidget {
  const _PeerRow({required this.peer, required this.onTap});
  final LinkPeer peer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final offline = peer.state == PeerState.offline;
    final row = HubRow(
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          HubIconTile(icon: linkPeerIcon(peer.kind)),
          if (peer.state == PeerState.available)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: c.surface,
                  shape: BoxShape.circle,
                ),
                child: const StatusDot(color: hubOnline),
              ),
            ),
        ],
      ),
      title: peer.name,
      subtitle: peerSubtitle(context, peer),
      trailing: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: switch (peer.state) {
          PeerState.pairing || PeerState.connecting => SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 1.8, color: c.fg2),
          ),
          final state => Text(
            switch (state) {
              PeerState.discovered => context.l10n.pair,
              PeerState.offline => context.l10n.offline,
              _ => context.l10n.connect,
            },
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: state == PeerState.offline ? c.fg3 : c.fg,
            ),
          ),
        },
      ),
      onTap: switch (peer.state) {
        PeerState.connecting || PeerState.pairing => null,
        _ => onTap,
      },
    );
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 300),
      opacity: offline ? .55 : 1,
      child: row,
    );
  }
}

/// 标题右侧：搜索中显示转圈，停下后可以重新搜索。
class _ScanStatus extends StatelessWidget {
  const _ScanStatus({
    required this.scanning,
    required this.onRescan,
    this.label,
  });
  final bool scanning;
  final VoidCallback onRescan;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: scanning
          ? Row(
              key: const ValueKey('scan'),
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: c.fg3,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  label ?? context.l10n.searchingLocalNetwork,
                  style: TextStyle(fontSize: 13, color: c.fg3),
                ),
              ],
            )
          : Pressable(
              key: const ValueKey('idle'),
              scale: .94,
              semanticLabel: context.l10n.searchAgain,
              onTap: onRescan,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded, size: 16, color: c.fg2),
                    const SizedBox(width: 5),
                    Text(
                      context.l10n.searchAgain,
                      style: TextStyle(fontSize: 13, color: c.fg2),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _HeroPlaceholder extends StatelessWidget {
  const _HeroPlaceholder({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.busy,
  });
  final IconData icon;
  final String title, subtitle;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return GlassCard(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
      radius: 24,
      child: Column(
        children: [
          _Radar(icon: icon, active: busy),
          const SizedBox(height: 14),
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.45, color: c.fg2),
          ),
        ],
      ),
    );
  }
}

/// 搜索/连接时向外扩散的圆环。
class _Radar extends StatefulWidget {
  const _Radar({required this.icon, required this.active});
  final IconData icon;
  final bool active;

  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with VisualTicks, VisualLoop {
  @override
  Duration get cycle => const Duration(seconds: 2);

  @override
  bool get looping => widget.active;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox.square(
      dimension: 84,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.active && !Motion.reduced(context))
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _Rings(phase, c.fg)),
              ),
            ),
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: c.fg.withValues(alpha: .07),
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, size: 24, color: c.fg),
          ),
        ],
      ),
    );
  }
}

class _Rings extends CustomPainter {
  _Rings(this.phase, this.color) : super(repaint: phase);
  final ValueNotifier<double> phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = Paint()
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    for (final offset in const [0.0, .5]) {
      final t = (phase.value + offset) % 1;
      stroke.color = color.withValues(alpha: .18 * (1 - t));
      canvas.drawCircle(center, 22 + 20 * t - stroke.strokeWidth / 2, stroke);
    }
  }

  @override
  bool shouldRepaint(_Rings old) => old.phase != phase || old.color != color;
}

/// 刚连上：和连接中的占位同一张卡片，图标在原地裂成手机与电脑两端。
class _EstablishedCard extends StatelessWidget {
  const _EstablishedCard({
    super.key,
    required this.peer,
    required this.onFinished,
  });
  final LinkPeer peer;
  final VoidCallback onFinished;

  @override
  Widget build(BuildContext context) => GlassCard(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
    radius: 24,
    child: LinkEstablished(
      peerIcon: linkPeerIcon(peer.kind),
      title: context.l10n.connected,
      subtitle: [peer.name, ?peer.address].join(' · '),
      onFinished: onFinished,
    ),
  );
}

class _SelectTile extends StatelessWidget {
  const _SelectTile({required this.icon, required this.on});
  final IconData icon;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: on ? c.fg : c.fg.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon, size: 21, color: on ? c.bg : c.fg),
    );
  }
}

/// 已连接的 Echo Link 设备：状态、PC 正在播放和遥控模式开关。
class _LinkHero extends StatelessWidget {
  const _LinkHero({
    super.key,
    required this.peer,
    required this.directory,
    required this.remote,
    required this.services,
  });
  final LinkPeer peer;
  final LinkDirectory directory;
  final RemoteController remote;
  final LinkHubServices services;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: remote,
    builder: (context, _) => _card(context),
  );

  Widget _card(BuildContext context) {
    final c = EchoColors.of(context);
    final now = remote.connectedPlayback;
    final cover = now == null ? const CoverArt(7) : pcCover(now, remote);
    final ink = c.tintInk(cover.hue);
    final playing = now?.playing ?? false;
    final actions = LinkDeviceActions(context, remote, services);
    final preview = remote.companion == null;
    final canRemote =
        !peer.libraryOnly && !remote.pcOutputOnly && remote.canUseRemoteMode;
    return Pressable(
      scale: .985,
      onTap: () => openLinkDevice(
        context,
        peer: peer,
        directory: directory,
        remote: remote,
        services: services,
      ),
      child: GlassCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 6),
        radius: 24,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                HubIconTile(icon: linkPeerIcon(peer.kind), size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        peer.name,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.3,
                          color: c.fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          const StatusDot(color: hubOnline, pulse: true),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              context.l10n.connectedDeviceDetail(
                                peer.libraryOnly
                                    ? context.l10n.linkPeerReadOnly(
                                        peer.address ?? '',
                                      )
                                    : peer.address ?? '',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: c.fg2),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (preview || actions.canTransfer)
                  _HeaderIcon(
                    icon: Icons.swap_vert_rounded,
                    label: context.l10n.songTransfer,
                    onTap: preview
                        ? () => showEchoToast(
                            context,
                            context.l10n.openSongTransfer,
                          )
                        : actions.openTransfers,
                  ),
                _HeaderIcon(
                  icon: Icons.more_horiz_rounded,
                  label: context.l10n.deviceOptions,
                  onTap: () => showPeerMenu(
                    context,
                    peer,
                    directory,
                    actions: preview ? null : actions,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (peer.libraryOnly)
              HubRow(
                leading: const HubIconTile(icon: Icons.library_music_rounded),
                title: context.l10n.linkBrowsePc,
                subtitle: context.l10n.linkReadOnlyDetail,
                trailing: Icon(Icons.chevron_right_rounded, color: c.fg3),
                onTap: actions.canBrowse ? actions.openCatalog : null,
              )
            else ...[
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 44,
                      child: CoverImage(cover, radius: 9),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            now?.title ?? context.l10n.readingComputerPlayback,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: now == null ? c.fg2 : ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            now == null
                                ? remote.errorLabel(context.l10n) ?? ''
                                : context.l10n.pcArtist(now.artist),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: c.fg2),
                          ),
                        ],
                      ),
                    ),
                    _RoundIcon(
                      icon: playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      filled: true,
                      onTap: now == null ? null : remote.toggle,
                    ),
                    _RoundIcon(
                      icon: Icons.skip_next_rounded,
                      onTap: remote.canSkip(1) ? () => remote.skip(1) : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: LinkPlaybackProgress(
                  remote: remote,
                  now: now,
                  ink: ink,
                  compact: true,
                ),
              ),
            ],
            if (canRemote) ...[
              const SizedBox(height: 6),
              _RemoteModeRow(
                on: remote.remoteMode,
                device: peer.name,
                onChanged: (v) {
                  remote.setRemoteMode(v);
                  showEchoToast(
                    context,
                    v
                        ? context.l10n.controllingDevice(peer.name)
                        : context.l10n.playPcTracksOnThisPhone,
                  );
                },
              ),
            ] else
              const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

/// 遥控模式开关：开启后 PC 曲库的点播在电脑上输出；关闭时从电脑取流在手机上播放。
class _RemoteModeRow extends StatelessWidget {
  const _RemoteModeRow({
    required this.on,
    required this.device,
    required this.onChanged,
  });
  final bool on;
  final String device;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return MergeSemantics(
      child: Pressable(
        scale: .98,
        onTap: () => onChanged(!on),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 4, 8),
          child: Row(
            children: [
              Icon(Icons.settings_remote_rounded, size: 20, color: c.fg),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.remoteForDevice(device),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: c.fg,
                      ),
                    ),
                    const SizedBox(height: 1),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Text(
                        on
                            ? context.l10n.pcLibraryPlaysOn(device)
                            : context.l10n.pcLibraryOnThisPhone,
                        key: ValueKey(on),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.fg2),
                      ),
                    ),
                  ],
                ),
              ),
              EchoSwitch(
                value: on,
                onChanged: onChanged,
                activeColor: hubOnline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .86,
    semanticLabel: label,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.all(7),
      child: Icon(icon, size: 22, color: EchoColors.of(context).fg2),
    ),
  );
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.icon,
    required this.onTap,
    this.filled = false,
  });
  final IconData icon;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .86,
      onTap: onTap,
      child: Container(
        width: filled ? 40 : 34,
        height: filled ? 40 : 34,
        margin: const EdgeInsets.only(left: 2),
        decoration: filled
            ? BoxDecoration(color: c.fg, shape: BoxShape.circle)
            : null,
        child: SwapIcon(icon, size: 24, color: filled ? c.bg : c.fg),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String title, subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => HubRow(
    leading: HubIconTile(icon: icon),
    title: title,
    subtitle: subtitle,
    trailing: EchoSwitch(
      value: value,
      onChanged: onChanged,
      activeColor: hubOnline,
    ),
    onTap: onChanged == null ? null : () => onChanged!(!value),
  );
}
