import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/press_highlight.dart';
import '../../../design/toast.dart';
import '../../../l10n/localization.dart';
import '../../settings/settings_rows.dart';
import '../connected_device.dart';
import 'hub_models.dart';
import 'hub_sheets.dart';
import 'link_directory.dart';
import 'link_hub_services.dart';

/// 设置「互联」里的附近电脑：页面在前台时搜索局域网，列出新发现和可连接的电脑，
/// 点新电脑配对、点已配对的直接连接。已连接的电脑由上一行显示，这里不重复。
class NearbyComputers extends StatefulWidget {
  const NearbyComputers({super.key});

  @override
  State<NearbyComputers> createState() => _NearbyComputersState();
}

class _NearbyComputersState extends State<NearbyComputers> {
  LinkDirectory? _dir;
  bool _visible = false;
  bool _searching = false;
  Timer? _visibilityChange;
  String? _connecting;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dir ??= ConnectedDevice.of(context).directory;
    // 推入子页或切走标签时停止搜索，回到前台再搜。
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    // 回到前台马上搜；切走时等淡出走完再停，文案和高度变化不落在淡出帧里。
    _visibilityChange?.cancel();
    _visibilityChange = Timer(
      visible ? Duration.zero : const Duration(milliseconds: 360),
      () {
        if (!mounted || _visible != visible) return;
        _searching = visible;
        if (visible) {
          _dir?.rescan(requestPermission: _dir?.permissionRequired == false);
        } else {
          _dir?.pause();
        }
      },
    );
  }

  @override
  void dispose() {
    _visibilityChange?.cancel();
    if (_searching) _dir?.pause();
    super.dispose();
  }

  static bool _listed(LinkPeer p) => switch (p.state) {
    PeerState.discovered ||
    PeerState.available ||
    PeerState.connecting ||
    PeerState.pairing => true,
    PeerState.connected || PeerState.offline => false,
  };

  Future<void> _pick(LinkDirectory dir, LinkPeer peer) async {
    if (_connecting != null) return;
    if (peer.state == PeerState.discovered) {
      await showPairingSheet(context, peer, dir);
      return;
    }
    if (peer.state != PeerState.available) return;
    setState(() => _connecting = peer.id);
    final result = await dir.connect(peer.id);
    if (!mounted) return;
    setState(() => _connecting = null);
    if (result == LinkAddResult.needsPairing) {
      await showPairingSheet(context, peer, dir);
    } else if (linkAddLabel(context, result, peer.name) case final message?) {
      showEchoToast(context, message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dir = _dir;
    if (dir == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: dir,
      builder: (context, _) {
        final c = EchoColors.of(context);
        final l10n = context.l10n;
        final peers = dir.peers.where(_listed).toList();
        final scanning = dir.scanning;
        Widget spinner() => SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 1.8, color: c.fg3),
        );
        final rows = <Widget>[
          for (final p in peers)
            PressHighlight(
              key: ValueKey(p.id),
              onTap: () => _pick(dir, p),
              semanticLabel: p.name,
              child: SettingRowBody(
                label: p.name,
                sub: peerSubtitle(context, p),
                leading: SettingTile(
                  icon: switch (p.kind) {
                    'laptop' => Icons.laptop_mac_rounded,
                    _ => Icons.computer_rounded,
                  },
                  dot: p.state == PeerState.available ? true : null,
                ),
                trailing:
                    _connecting == p.id ||
                        p.state == PeerState.connecting ||
                        p.state == PeerState.pairing
                    ? Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: spinner(),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Text(
                          p.state == PeerState.discovered
                              ? l10n.pair
                              : l10n.connect,
                          style: TextStyle(
                            fontSize: 15,
                            color: settingsAccent(context),
                          ),
                        ),
                      ),
              ),
            ),
          // 搜索状态：搜索中转圈；停下后可以重新搜索。
          PressHighlight(
            key: const ValueKey('scan'),
            onTap: scanning ? null : () => dir.rescan(requestPermission: true),
            semanticLabel: scanning
                ? l10n.searchingLocalNetwork
                : l10n.searchAgain,
            child: SettingRowBody(
              label: scanning
                  ? l10n.searchingLocalNetwork
                  : dir.permissionRequired
                  ? l10n.permissionNeeded
                  : peers.isEmpty
                  ? l10n.noComputersFound
                  : l10n.searchAgain,
              sub: dir.permissionRequired
                  ? l10n.castLocalNetworkPermission
                  : null,
              labelColor: scanning || peers.isEmpty
                  ? c.fg3
                  : settingsAccent(context),
              leading: SizedBox.square(
                dimension: 32,
                child: Center(
                  child: scanning
                      ? spinner()
                      : Icon(
                          peers.isEmpty
                              ? Icons.wifi_find_rounded
                              : Icons.refresh_rounded,
                          size: 19,
                          color: c.fg3,
                        ),
                ),
              ),
              trailing: !scanning && peers.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(
                        dir.permissionRequired
                            ? l10n.requestAppPermission
                            : l10n.searchAgain,
                        style: TextStyle(
                          fontSize: 15,
                          color: settingsAccent(context),
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ];
        return AnimatedSize(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 62),
                    child: Container(
                      height: .5,
                      color: c.isDark
                          ? const Color(0x1FFFFFFF)
                          : const Color(0x1A111118),
                    ),
                  ),
                rows[i],
              ],
            ],
          ),
        );
      },
    );
  }
}
