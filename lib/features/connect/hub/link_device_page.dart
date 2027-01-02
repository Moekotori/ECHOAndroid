import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageRoute, CupertinoSlidingSegmentedControl;
import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/choice_sheet.dart';
import '../../../design/colors.dart';
import '../../../design/cover_art.dart';
import '../../../design/echo_haptics.dart';
import '../../../design/echo_switch.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../../../design/pressable.dart';
import '../../../design/single_pointer_guard.dart';
import '../../../design/stagger.dart';
import '../../../design/toast.dart';
import '../../../l10n/localization.dart';
import '../../settings/settings_catalog.dart';
import '../../settings/settings_scaffold.dart';
import '../remote_controller.dart';
import '../pc_playing_lyrics.dart';
import '../pc_output_sheet.dart';
import '../pc_plugins_page.dart';
import '../remote_mini_player.dart';
import '../dsp/pc_dsp_page.dart';
import 'hub_models.dart';
import 'hub_sheets.dart' show showPairingSheet;
import 'hub_widgets.dart';
import 'devices_pane.dart' show PhoneShareRow;
import 'link_directory.dart';
import 'link_hub_services.dart';
import '../../../design/glass.dart';

/// 在互联标签的导航栈里推入已连接电脑的详情页。
void openLinkDevice(
  BuildContext context, {
  required LinkPeer peer,
  required LinkDirectory directory,
  required RemoteController remote,
  LinkHubServices services = const LinkHubServices(),
}) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => LinkDevicePage(
        peer: peer,
        directory: directory,
        remote: remote,
        services: services,
      ),
    ),
  );
}

/// 已连接电脑的详情：正在播放与完整遥控、接力续播、电脑上的内容、本机共享和设备管理。
///
/// 真实会话按电脑公告的能力显示各项，入口复用正式页面；样例会话没有 [CompanionSession]，
/// 音量、播放顺序和速度用页内状态，子页面入口只提示预览。
class LinkDevicePage extends StatefulWidget {
  const LinkDevicePage({
    super.key,
    required this.peer,
    required this.directory,
    required this.remote,
    this.services = const LinkHubServices(),
  });
  final LinkPeer peer;
  final LinkDirectory directory;
  final RemoteController remote;
  final LinkHubServices services;

  @override
  State<LinkDevicePage> createState() => _LinkDevicePageState();
}

class _LinkDevicePageState extends State<LinkDevicePage> {
  double _volume = .62;
  LinkPlaybackOrder _order = LinkPlaybackOrder.repeatAll;
  double _rate = 1;
  bool _presence = false;
  bool _share = true;

  RemoteController get _remote => widget.remote;
  bool get _real => !_remote.preview;
  bool get _activePeer =>
      _remote.companion?.target.origin.toString() == widget.peer.id;

  @override
  void initState() {
    super.initState();
    // The desktop plugin host can attach to Core after pairing. Playback
    // events alone do not carry capability changes.
    if (_activePeer &&
        _remote.connectedDevice?.authorization == LinkAuthorization.paired) {
      _remote.refresh();
    }
  }

  double _volumeOf(RemotePlayback? now) => _real ? now?.volume ?? 0 : _volume;

  LinkPlaybackOrder _orderOf(RemotePlayback? now) => _real
      ? LinkPlaybackOrder.values
                .where((o) => o.wireValue == now?.playbackOrder)
                .firstOrNull ??
            LinkPlaybackOrder.sequential
      : _order;

  double _rateOf(RemotePlayback? now) => _real ? now?.playbackRate ?? 1 : _rate;

  void _setVolume(double v) =>
      _real ? _remote.setVolume(v) : setState(() => _volume = v);

  /// 按电脑公告的播放顺序轮换；旧电脑只声明部分顺序时跳过不支持的。
  void _cycleOrder(RemotePlayback? now) {
    final device = _remote.connectedDevice;
    final cycle = [
      for (final o in const [
        LinkPlaybackOrder.sequential,
        LinkPlaybackOrder.repeatAll,
        LinkPlaybackOrder.repeatOne,
        LinkPlaybackOrder.shuffle,
      ])
        if (!_real || device?.supportsPlaybackOrder(o) == true) o,
    ];
    if (cycle.isEmpty) return;
    final at = cycle.indexOf(_orderOf(now));
    final next = cycle[(at + 1) % cycle.length];
    EchoHaptics.selectionClick(context);
    _real ? _remote.setPlaybackOrder(next) : setState(() => _order = next);
    showEchoToast(context, _orderLabel(context, next));
  }

  Future<void> _pickRate(RemotePlayback? now) async {
    final session = _remote.companion;
    const rates = ['0.5', '0.75', '1.0', '1.25', '1.5', '2.0'];
    final current = _rateOf(now);
    final picked = await showChoiceSheet(
      context,
      title: context.l10n.linkPlaybackRate,
      options: [
        for (final r in rates)
          (r, r == '1.0' ? context.l10n.linkNormalSpeed : null),
      ],
      selected: rates.firstWhere(
        (r) => double.parse(r) == current,
        orElse: () => '1.0',
      ),
      optionLabel: (r) => '$r×',
      note: context.l10n.linkPlaybackRateDetail,
    );
    if (picked == null ||
        !mounted ||
        (_real && (!_activePeer || !identical(session, _remote.companion)))) {
      return;
    }
    final v = double.parse(picked);
    _real ? _remote.setPlaybackRate(v) : setState(() => _rate = v);
  }

  Future<void> _pickShuffleRule(LinkShuffleRule current) async {
    final session = _remote.companion;
    final l10n = context.l10n;
    final row = shuffleRuleSetting(l10n);
    final picked = await showChoiceSheet(
      context,
      title: row.label,
      options: row.options,
      selected: current.name,
      optionLabel: (value) => settingValueLabel(l10n, row.key, value),
      note: row.note,
    );
    if (picked == null ||
        !mounted ||
        !_activePeer ||
        !identical(session, _remote.companion)) {
      return;
    }
    _remote.setShuffleRule(LinkShuffleRule.values.byName(picked));
  }

  void _soon(String label) =>
      showEchoToast(context, context.l10n.linkSampleAction(label));

  /// 真实会话打开正式页面，样例只提示。
  VoidCallback _open(String label, VoidCallback real) =>
      _real ? real : () => _soon(label);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.directory,
      _remote,
      widget.services.phone,
    ]),
    builder: (context, _) {
      final peer =
          widget.directory.peers
              .where((p) => p.id == widget.peer.id)
              .firstOrNull ??
          widget.peer;
      if (_real && !_activePeer) {
        return LargeTitleScaffold(
          title: peer.name,
          onBack: () => Navigator.of(context).maybePop(),
          slivers: [
            SliverToBoxAdapter(
              child: _StatusStrip(
                peer: peer.copyWith(state: PeerState.offline),
              ),
            ),
          ],
        );
      }
      final now = _remote.connectedPlayback;
      final online = peer.state == PeerState.connected;
      final l10n = context.l10n;
      final actions = LinkDeviceActions(context, _remote, widget.services);
      final device = _remote.connectedDevice;
      final session = _remote.companion;
      final canOutput = device?.canControlOutput == true && session != null;
      final canDsp = device?.canControlDsp == true && session != null;
      final canPlugins = device?.canControlPlugins == true && session != null;
      final pairDsp = device?.dspNeedsPairing == true;
      final readOnly = _real ? device?.canControlPlayback == false : false;
      final controllable = !_real || actions.canControl;
      bool supports(String action) =>
          !_real || device?.supportsPlaybackAction(action) == true;
      final sharing = actions.sharing;
      final continuing =
          _real && (actions.canResumeOnPhone || actions.canResumeOnPc);
      return LargeTitleScaffold(
        title: peer.name,
        onBack: () => Navigator.of(context).maybePop(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StaggerIn(order: 0, child: _StatusStrip(peer: peer)),
                if (controllable &&
                    device != null &&
                    device.playbackZones.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: CupertinoSlidingSegmentedControl<int>(
                      groupValue: device.activeZone,
                      children: {
                        for (final zone in device.playbackZones)
                          zone: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              zone == 1 ? l10n.linkZoneOne : l10n.linkZoneTwo,
                            ),
                          ),
                      },
                      onValueChanged: (zone) {
                        if (zone != null && !_remote.busy) {
                          _remote.selectZone(zone);
                        }
                      },
                    ),
                  ),
                if (controllable)
                  StaggerIn(
                    order: 1,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                      child: _NowPlayingCard(
                        remote: _remote,
                        now: online ? now : null,
                        volume: _volumeOf(now),
                        order: _orderOf(now),
                        rate: _rateOf(now),
                        onVolume: !_real || now?.volumeControlEnabled == true
                            ? _setVolume
                            : null,
                        onOrder: supports('setPlaybackOrder')
                            ? () => _cycleOrder(now)
                            : null,
                        onRate: supports('setPlaybackRate')
                            ? () => _pickRate(now)
                            : null,
                      ),
                    ),
                  ),
                if (controllable && _remote.supportsShuffleRule)
                  if (now?.shuffleRule case final rule?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                      child: HubCard(
                        children: [
                          _NavRow(
                            icon: Icons.shuffle_rounded,
                            title: l10n.shuffleMode,
                            detail: settingValueLabel(
                              l10n,
                              'shuffleMode',
                              rule.name,
                            ),
                            onTap: _remote.busy
                                ? null
                                : () => _pickShuffleRule(rule),
                          ),
                        ],
                      ),
                    ),
                if (canOutput || canDsp || pairDsp || canPlugins)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        HubCard(
                          children: [
                            if (canOutput)
                              PcOutputRow(
                                remote: _remote,
                                session: session,
                                now: now,
                              ),
                            if (canDsp || pairDsp)
                              _NavRow(
                                icon: Icons.graphic_eq_rounded,
                                title: l10n.pcDspTitle,
                                detail: pairDsp ? l10n.pair : '',
                                onTap: canDsp
                                    ? () => Navigator.of(context).push(
                                        CupertinoPageRoute<void>(
                                          builder: (_) => PcDspPage.live(
                                            deviceName: device!.name,
                                            remote: _remote,
                                            session: session,
                                          ),
                                        ),
                                      )
                                    : () => showPairingSheet(
                                        context,
                                        peer,
                                        widget.directory,
                                      ),
                              ),
                            if (canPlugins)
                              _NavRow(
                                icon: Icons.extension_outlined,
                                title: l10n.pcPlugins,
                                detail: '',
                                onTap: () => Navigator.of(context).push(
                                  CupertinoPageRoute<void>(
                                    builder: (_) => PcPluginsPage(
                                      remote: _remote,
                                      session: session,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        if (pairDsp)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 7, 4, 0),
                            child: Text(
                              l10n.pcDspPair,
                              style: TextStyle(
                                color: EchoColors.of(context).fg2,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (actions.session != null)
                  HubSection(
                    title: l10n.linkDiagnostics,
                    child: HubCard(
                      children: [
                        _NavRow(
                          icon: Icons.network_check_rounded,
                          title: l10n.linkTestConnection,
                          detail: '',
                          onTap: actions.openDiagnostics,
                        ),
                      ],
                    ),
                  ),
                if (readOnly)
                  StaggerIn(
                    order: 1,
                    child: HubSection(
                      title: l10n.linkReadOnlyLibrary,
                      footer: l10n.linkReadOnlyDetail,
                      child: HubCard(
                        children: [
                          _NavRow(
                            icon: Icons.library_music_rounded,
                            title: l10n.linkBrowsePc,
                            detail: '',
                            onTap: actions.openCatalog,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (controllable && !_remote.pcOutputOnly)
                  StaggerIn(
                    order: 3,
                    child: HubSection(
                      title: l10n.remoteControl,
                      child: HubCard(
                        children: [
                          _SwitchRow(
                            icon: Icons.settings_remote_rounded,
                            title: l10n.remoteForDevice(peer.name),
                            subtitle: _remote.remoteMode
                                ? l10n.pcLibraryPlaysOn(peer.name)
                                : l10n.pcLibraryOnThisPhone,
                            value: _remote.remoteMode,
                            onChanged: _remote.canUseRemoteMode
                                ? _remote.setRemoteMode
                                : null,
                          ),
                          if (!_real || actions.canPresence)
                            _SwitchRow(
                              icon: Icons.podcasts_rounded,
                              title: l10n.linkPhonePresence,
                              subtitle: l10n.linkPhonePresenceDetail,
                              value: _real
                                  ? _remote.phonePresenceEnabled
                                  : _presence,
                              onChanged: _real
                                  ? _remote.setPhonePresence
                                  : (v) => setState(() => _presence = v),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (continuing)
                  StaggerIn(
                    order: 3,
                    child: HubSection(
                      title: l10n.linkQueueHandoff,
                      child: HubCard(
                        children: [
                          if (actions.canResumeOnPhone)
                            _NavRow(
                              icon: Icons.smartphone_rounded,
                              title: l10n.resumeOnPhone,
                              detail: now?.title ?? '',
                              onTap: _remote.busy
                                  ? null
                                  : actions.resumeOnPhone,
                            ),
                          if (actions.canResumeOnPc)
                            _NavRow(
                              icon: Icons.desktop_windows_rounded,
                              title: l10n.resumeOnComputer,
                              detail: '',
                              onTap: _remote.busy ? null : actions.resumeOnPc,
                            ),
                        ],
                      ),
                    ),
                  ),
                if (controllable)
                  StaggerIn(
                    order: 4,
                    child: HubSection(
                      title: l10n.linkComputerContent,
                      child: HubCard(
                        children: [
                          if (!_real || actions.canBrowse)
                            _NavRow(
                              icon: Icons.library_music_rounded,
                              title: l10n.linkBrowsePc,
                              detail: '',
                              onTap: _open(
                                l10n.linkBrowsePc,
                                actions.openCatalog,
                              ),
                            ),
                          _NavRow(
                            icon: Icons.queue_music_rounded,
                            title: l10n.playQueue,
                            detail: '',
                            onTap: _open(l10n.playQueue, actions.openQueue),
                          ),
                          if (!_real || actions.canTransfer)
                            _NavRow(
                              icon: Icons.swap_vert_rounded,
                              title: l10n.linkSendSongs,
                              detail: '',
                              onTap: _open(
                                l10n.linkSendSongs,
                                actions.openTransfers,
                              ),
                            ),
                          if (!_real || actions.canSync)
                            _NavRow(
                              icon: Icons.sync_rounded,
                              title: l10n.linkCollectionSync,
                              detail: actions.syncNeedsPairing
                                  ? l10n.linkAuthDirect
                                  : '',
                              onTap: actions.syncNeedsPairing
                                  ? null
                                  : _open(
                                      l10n.linkCollectionSync,
                                      actions.openCollectionSync,
                                    ),
                            ),
                          if (!_real || actions.canPersonalSync)
                            _NavRow(
                              icon: Icons.history_rounded,
                              title: l10n.linkPersonalSync,
                              detail: '',
                              onTap: actions.syncNeedsPairing
                                  ? null
                                  : _open(
                                      l10n.linkPersonalSync,
                                      actions.openPersonalSync,
                                    ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (!_real || sharing != null)
                  StaggerIn(
                    order: 5,
                    child: HubSection(
                      title: l10n.thisPhone,
                      footer: l10n.linkPhoneServicesFooter,
                      child: HubCard(
                        children: [
                          if (sharing != null)
                            PhoneShareRow(sharing: sharing)
                          else
                            _SwitchRow(
                              icon: Icons.phonelink_rounded,
                              title: l10n.linkSharePhone,
                              subtitle: _share
                                  ? l10n.linkSampleLibraryVisible(108)
                                  : l10n.offShort,
                              value: _share,
                              onChanged: (v) => setState(() => _share = v),
                            ),
                          _NavRow(
                            icon: Icons.cast_rounded,
                            title: l10n.linkCastTrack,
                            detail: '',
                            onTap: _open(
                              l10n.linkCastTrack,
                              actions.castPhoneSongs,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (controllable)
                  StaggerIn(
                    order: 6,
                    child: HubSection(
                      title: l10n.linkWeb,
                      child: Row(
                        children: [
                          Expanded(
                            child: _WideButton(
                              icon: Icons.open_in_browser_rounded,
                              label: l10n.linkWebRemote,
                              onTap: _open(
                                l10n.linkWebRemote,
                                () => actions.openWeb(bigScreen: false),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _WideButton(
                              icon: Icons.tv_rounded,
                              label: l10n.linkBigScreen,
                              onTap: _open(
                                l10n.linkBigScreen,
                                () => actions.openWeb(bigScreen: true),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                StaggerIn(
                  order: 7,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
                    child: HubCard(
                      inset: 0,
                      children: [
                        _DangerRow(
                          label: l10n.disconnectDevice,
                          onTap: () {
                            widget.directory.disconnect(peer.id);
                            Navigator.of(context).maybePop();
                          },
                        ),
                        _DangerRow(
                          label: l10n.forgetDevice,
                          danger: true,
                          onTap: () {
                            unawaited(widget.directory.forget(peer.id));
                            Navigator.of(context).maybePop();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                  child: Text(
                    [
                      'Echo Link',
                      ?peer.address,
                      if (device != null)
                        device.authorization == LinkAuthorization.direct
                            ? l10n.linkAuthDirect
                            : l10n.linkAuthPaired,
                    ].join(' · '),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: EchoColors.of(context).fg3,
                    ),
                  ),
                ),
                // 留出底部悬浮坞的高度。
                const SizedBox(height: 132),
              ],
            ),
          ),
        ],
      );
    },
  );
}

String _clock(int ms) {
  final s = (ms / 1000).floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String _orderLabel(BuildContext context, LinkPlaybackOrder o) => switch (o) {
  LinkPlaybackOrder.sequential => context.l10n.linkSequential,
  LinkPlaybackOrder.shuffle => context.l10n.shuffle,
  LinkPlaybackOrder.repeatOne => context.l10n.repeatOne,
  LinkPlaybackOrder.repeatAll => context.l10n.repeatAll,
  LinkPlaybackOrder.shuffleRepeatOne => context.l10n.linkShuffleRepeatOne,
  LinkPlaybackOrder.shuffleRepeatAll => context.l10n.linkShuffleRepeatAll,
  LinkPlaybackOrder.smartRadio => context.l10n.linkSmartRadio,
};

IconData _orderIcon(LinkPlaybackOrder o) => switch (o) {
  LinkPlaybackOrder.sequential => Icons.trending_flat_rounded,
  LinkPlaybackOrder.repeatOne ||
  LinkPlaybackOrder.shuffleRepeatOne => Icons.repeat_one_rounded,
  LinkPlaybackOrder.repeatAll => Icons.repeat_rounded,
  LinkPlaybackOrder.shuffle ||
  LinkPlaybackOrder.shuffleRepeatAll => Icons.shuffle_rounded,
  LinkPlaybackOrder.smartRadio => Icons.radio_rounded,
};

/// 大标题下的一行：在线点、地址与延迟。
class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.peer});
  final LinkPeer peer;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final online = peer.state == PeerState.connected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
      child: Row(
        children: [
          StatusDot(color: online ? hubOnline : c.fg3, pulse: online),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              online
                  ? context.l10n.connectedDeviceDetail(peer.address ?? '')
                  : peerSubtitle(context, peer),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: c.fg3),
            ),
          ),
        ],
      ),
    );
  }
}

/// 电脑正在播放：纯色卡片。顶部封面与曲目，右侧放播放顺序和速度；
/// 中间是胶囊进度条，下面是居中的上一首/播放/下一首，最后是同样样式的音量条。
class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.remote,
    required this.now,
    required this.volume,
    required this.order,
    required this.rate,
    required this.onVolume,
    required this.onOrder,
    required this.onRate,
  });
  final RemoteController remote;
  final RemotePlayback? now;
  final double volume, rate;
  final LinkPlaybackOrder order;

  /// 电脑未开放对应能力时为 null，相应控件隐去。
  final ValueChanged<double>? onVolume;
  final VoidCallback? onOrder, onRate;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final now = this.now;
    final cover = now == null ? const CoverArt(7) : pcCover(now, remote);
    final ink = c.tintInk(cover.hue);
    final playing = now?.playing ?? false;
    final enabled = now != null;
    final spec = [
      if (now?.codec case final codec? when codec.isNotEmpty)
        codec.toUpperCase(),
      if (now?.bitDepth case final depth? when depth > 0) '$depth bit',
      if (now?.sampleRate case final rate? when rate > 0)
        '${rate % 1000 == 0 ? rate ~/ 1000 : rate / 1000} kHz',
      if (now?.bitrate case final rate? when rate > 0)
        '${rate >= 10000 ? (rate / 1000).round() : rate} kbps',
    ].join(' · ');
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox.square(
                dimension: 52,
                child: CoverImage(cover, radius: 10),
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
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: now == null ? c.fg2 : ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        context.l10n.pcArtist(now?.artist ?? ''),
                        if (now?.album case final album? when album.isNotEmpty)
                          album,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.fg2),
                    ),
                    if (spec.isNotEmpty)
                      Text(
                        spec,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: c.fg2),
                      ),
                  ],
                ),
              ),
              if (onOrder != null)
                _Ghost(
                  icon: _orderIcon(order),
                  label: _orderLabel(context, order),
                  size: 19,
                  dim: order == LinkPlaybackOrder.sequential,
                  onTap: enabled ? onOrder : null,
                ),
              if (onRate != null)
                Pressable(
                  scale: .9,
                  semanticLabel: context.l10n.linkPlaybackRate,
                  onTap: enabled ? onRate : null,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 38),
                    height: 38,
                    alignment: Alignment.center,
                    child: Text(
                      '${_trim(rate)}×',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: rate == 1 ? c.fg3 : c.fg,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          LinkPlaybackProgress(remote: remote, now: now, ink: ink),
          if (now != null &&
              (now.nextTrack != null ||
                  remote.playingMedia?.canReadLyrics == true))
            Row(
              children: [
                Expanded(
                  child: Text(
                    now.nextTrack == null
                        ? ''
                        : '${context.l10n.upNext} · ${now.nextTrack}',
                    style: TextStyle(fontSize: 12, color: c.fg2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (remote.playingMedia?.canReadLyrics == true)
                  TextButton.icon(
                    onPressed: () => showPcPlayingLyrics(context, remote),
                    icon: const Icon(Icons.lyrics_outlined, size: 17),
                    label: Text(context.l10n.lyrics),
                  ),
              ],
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _Ghost(
                icon: Icons.fast_rewind_rounded,
                label: context.l10n.previousTrack,
                size: 30,
                onTap: remote.canSkip(-1) ? () => remote.skip(-1) : null,
              ),
              const SizedBox(width: 28),
              _Ghost(
                icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                label: playing ? context.l10n.pause : context.l10n.play,
                size: 42,
                box: 56,
                onTap: enabled ? remote.toggle : null,
              ),
              const SizedBox(width: 28),
              _Ghost(
                icon: Icons.fast_forward_rounded,
                label: context.l10n.nextTrack,
                size: 30,
                onTap: remote.canSkip(1) ? () => remote.skip(1) : null,
              ),
            ],
          ),
          if (onVolume != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.volume_down_rounded, size: 18, color: c.fg3),
                const SizedBox(width: 10),
                Expanded(
                  child: _Capsule(
                    key: ValueKey((remote.sessionKey, remote.busy)),
                    value: volume,
                    fill: c.fg2,
                    semantic: (v) =>
                        '${context.l10n.volume} ${(v * 100).round()}%',
                    onCommit: enabled && !remote.busy ? onVolume : null,
                  ),
                ),
                const SizedBox(width: 10),
                Icon(Icons.volume_up_rounded, size: 18, color: c.fg3),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(1) : '$v';
}

/// 设备卡和详情页按会话锚点绘制进度。卡片仅画线，详情页松手才发一次定位。
class LinkPlaybackProgress extends StatefulWidget {
  const LinkPlaybackProgress({
    super.key,
    required this.remote,
    required this.now,
    required this.ink,
    this.compact = false,
  });
  final RemoteController remote;
  final RemotePlayback? now;
  final Color ink;
  final bool compact;

  @override
  State<LinkPlaybackProgress> createState() => _LinkPlaybackProgressState();
}

class _LinkPlaybackProgressState extends State<LinkPlaybackProgress>
    with VisualTicks {
  final _fraction = ValueNotifier(0.0);
  double? _preview;
  Object? _previewTarget;
  Object get _target => (widget.remote.sessionKey, widget.now?.playbackKey);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LinkPlaybackProgress old) {
    super.didUpdateWidget(old);
    if (_previewTarget != _target || widget.compact || widget.remote.busy) {
      _preview = null;
      _previewTarget = null;
    }
    _sync();
  }

  void _sync() {
    final now = widget.now;
    visualRate =
        now != null && now.playing && now.durationMs > 0 && _preview == null
        ? VisualRate.forTrack(
            Duration(milliseconds: now.durationMs),
            now.playbackRate,
          )
        : null;
    _fraction.value = _preview ?? widget.remote.progress();
  }

  (int, int, int) _labels(double t) {
    final ms = widget.compact ? 0 : widget.now?.durationMs ?? 0;
    return (
      (t * 100).round(),
      (t * ms).round() ~/ 1000,
      ((1 - t) * ms).round() ~/ 1000,
    );
  }

  @override
  void onVisualTick(Duration delta) {
    final old = _fraction.value;
    _fraction.value = widget.remote.progress();
    // 只有读屏百分比或时间文字变化才更新组件，帧间只重绘进度线。
    if (_labels(old) != _labels(_fraction.value)) setState(() {});
  }

  void _previewAt(double? value) {
    _previewTarget = value == null ? null : _target;
    setState(() => _preview = value);
    _sync();
  }

  @override
  void dispose() {
    _fraction.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final now = widget.now;
    final t = _fraction.value;
    if (widget.compact) {
      return Semantics(
        value: '${(t * 100).round()}%',
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(double.infinity, 2),
            painter: _CapsulePainter(
              value: t,
              progress: _fraction,
              fill: widget.ink,
              rail: c.fg.withValues(alpha: .08),
            ),
          ),
        ),
      );
    }
    final duration = now?.durationMs ?? 0;
    final time = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: c.fg3,
    );
    return Column(
      children: [
        _Capsule(
          key: ValueKey((_target, widget.remote.busy)),
          value: t,
          progress: _fraction,
          fill: widget.ink,
          step: duration > 0 ? 10000 / duration : 0,
          semantic: (v) => _clock((v * duration).round()),
          onDrag: _previewAt,
          onCancel: () => _previewAt(null),
          onCommit: now == null || duration <= 0 || widget.remote.busy
              ? null
              : (v) {
                  _previewAt(null);
                  widget.remote.seek(
                    (v * now.durationMs).round(),
                    playbackId: now.playbackId,
                  );
                },
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(_clock((t * duration).round()), style: time),
            const Spacer(),
            Text(
              duration == 0
                  ? '--:--'
                  : '-${_clock(((1 - t) * duration).round())}',
              style: time,
            ),
          ],
        ),
      ],
    );
  }
}

/// 无滑块的胶囊条：平时 6 px，按住变粗；拖动只改本地显示，松手时 [onCommit] 一次。
class _Capsule extends StatefulWidget {
  const _Capsule({
    super.key,
    required this.value,
    required this.fill,
    required this.onCommit,
    this.onDrag,
    this.onCancel,
    this.progress,
    this.semantic,
    this.step = .05,
  });
  final double value;
  final Color fill;
  final ValueChanged<double>? onCommit;
  final ValueChanged<double>? onDrag;
  final VoidCallback? onCancel;
  final ValueNotifier<double>? progress;
  final String Function(double)? semantic;
  final double step;

  @override
  State<_Capsule> createState() => _CapsuleState();
}

class _CapsuleState extends State<_Capsule> {
  double? _drag;
  bool _aborted = false;

  void _cancel() {
    if (_drag == null) return;
    setState(() => _drag = null);
    widget.onCancel?.call();
  }

  void _set(Offset p, double width) {
    if (_aborted || width <= 0) return;
    final v = (p.dx / width).clamp(0.0, 1.0);
    setState(() => _drag = v);
    widget.onDrag?.call(v);
  }

  void _end() {
    final v = _drag;
    setState(() => _drag = null);
    if (v == null) return;
    EchoHaptics.selectionClick(context);
    widget.onCommit?.call(v);
  }

  void _adjust(double next) {
    if (_drag != null || widget.onCommit == null) return;
    EchoHaptics.selectionClick(context);
    widget.onCommit!(next);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final on = widget.onCommit != null;
    final active = _drag != null;
    final value = (_drag ?? widget.value).clamp(0.0, 1.0);
    final up = (value + widget.step).clamp(0.0, 1.0);
    final down = (value - widget.step).clamp(0.0, 1.0);
    String label(double v) =>
        widget.semantic?.call(v) ?? '${(v * 100).round()}%';
    return Semantics(
      slider: true,
      enabled: on,
      value: label(value),
      increasedValue: on && up > value ? label(up) : null,
      decreasedValue: on && down < value ? label(down) : null,
      onIncrease: on && up > value ? () => _adjust(up) : null,
      onDecrease: on && down < value ? () => _adjust(down) : null,
      child: SinglePointerGuard(
        onBegin: () => _aborted = false,
        onAbort: () {
          _aborted = true;
          _cancel();
        },
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onHorizontalDragStart: on
                ? (d) => _set(d.localPosition, box.maxWidth)
                : null,
            onHorizontalDragUpdate: on
                ? (d) => _set(d.localPosition, box.maxWidth)
                : null,
            onHorizontalDragEnd: on ? (_) => _end() : null,
            onHorizontalDragCancel: on ? _cancel : null,
            onTapDown: on ? (d) => _set(d.localPosition, box.maxWidth) : null,
            onTapUp: on ? (_) => _end() : null,
            onTapCancel: on ? _cancel : null,
            child: SizedBox(
              width: box.maxWidth,
              height: 20,
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: active ? 10 : 6),
                  duration: Motion.of(context, Motion.fast),
                  curve: Curves.easeOut,
                  builder: (context, h, _) => RepaintBoundary(
                    child: CustomPaint(
                      size: Size(box.maxWidth, h),
                      painter: _CapsulePainter(
                        value: value,
                        progress: active ? null : widget.progress,
                        fill: on ? widget.fill : c.fg3,
                        rail: c.fg.withValues(alpha: .08),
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
  }
}

class _CapsulePainter extends CustomPainter {
  _CapsulePainter({
    required this.value,
    required this.fill,
    required this.rail,
    this.progress,
  }) : super(repaint: progress);
  final ValueNotifier<double>? progress;
  final double value;
  final Color fill, rail;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas.drawRRect(r, Paint()..color = rail);
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width * (progress?.value ?? value), size.height),
      Paint()..color = fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CapsulePainter old) =>
      old.progress != progress ||
      old.value != value ||
      old.fill != fill ||
      old.rail != rail;
}

class _Ghost extends StatelessWidget {
  const _Ghost({
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 22,
    this.box = 40,
    this.dim = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size, box;

  /// 次要状态（如顺序播放）用浅灰显示。
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .86,
      semanticLabel: label,
      onTap: onTap,
      child: SizedBox.square(
        dimension: box,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          transitionBuilder: (child, a) =>
              ScaleTransition(scale: a, child: child),
          child: Icon(
            icon,
            key: ValueKey(icon),
            size: size,
            color: onTap == null || dim ? c.fg3 : c.fg,
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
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

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
  });
  final IconData icon;
  final String title, detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return HubRow(
      leading: HubIconTile(icon: icon),
      title: title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(detail, style: TextStyle(fontSize: 13.5, color: c.fg3)),
          const SizedBox(width: 2),
          Icon(Icons.chevron_right_rounded, size: 22, color: c.fg3),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _WideButton extends StatelessWidget {
  const _WideButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .96,
      onTap: onTap,
      child: GlassCard(
        height: 48,
        radius: 16,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 19, color: c.fg),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DangerRow extends StatelessWidget {
  const _DangerRow({
    required this.label,
    required this.onTap,
    this.danger = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .98,
      onTap: onTap,
      child: Container(
        height: 50,
        alignment: Alignment.center,
        color: const Color(0x00000000),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: danger ? const Color(0xFFFF453A) : c.fg,
          ),
        ),
      ),
    );
  }
}
