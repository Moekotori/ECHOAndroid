import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/adaptive_layout.dart';
import '../../../design/colors.dart';
import '../../../design/swap.dart';
import '../../../design/motion.dart';
import '../../../design/press_highlight.dart';
import '../../../design/sheet_frame.dart';
import '../../../design/sheet_pull.dart';
import '../../../design/toast.dart';
import '../connected_device.dart';
import 'hub_models.dart';
import 'hub_widgets.dart';
import 'link_directory.dart';
import 'link_established.dart';
import 'link_hub_services.dart';
import '../../../l10n/localization.dart';

/// 互联页的底部弹层：配对、添加设备、设备菜单、添加来源。

Future<T?> _sheet<T>(BuildContext context, WidgetBuilder builder) {
  final c = EchoColors.of(context);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: echoSheetConstraints,
    backgroundColor: const Color(0x00000000),
    elevation: 0,
    barrierColor: c.isDark ? const Color(0x85000000) : const Color(0x4D14141E),
    sheetAnimationStyle: sheetMotion(context),
    builder: (context) =>
        SheetPullDown(child: _SheetFrame(child: builder(context))),
  );
}

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: c.isDark ? c.surface : c.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: EdgeInsets.fromLTRB(20, 10, 20, 20 + mq.padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.fg.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Flexible(child: SingleChildScrollView(child: child)),
          ],
        ),
      ),
    );
  }
}

Widget _title(BuildContext context, String text, [String? sub]) {
  final c = EchoColors.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        text,
        style: TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          letterSpacing: -.4,
          color: c.fg,
        ),
      ),
      if (sub != null) ...[
        const SizedBox(height: 4),
        Text(sub, style: TextStyle(fontSize: 13.5, height: 1.45, color: c.fg2)),
      ],
    ],
  );
}

/// 配对或手动添加电脑，一个弹层搞定。
///
/// 在电脑 ECHO 的 Echo Link 设置里扫码（系统相机打开 `echo://pair`），
/// 或复制「客户端配对链接」粘贴到这里，经 `POST v2/pair` 换取凭据并连接。
/// Android 打开弹层时若剪贴板里已有配对链接，直接填入并连接，不用再点。
/// [peer] 为空时是「手动配对」：不限定哪台，链接里带着电脑地址，也接受
/// 跨网段、VPN 用的 IP 或主机名。
///
/// 连上后在弹层里播放 [LinkEstablished] 再收起；[celebrate] 为 false 时立刻收起，
/// 由下面的页面自己播（互联页的设备卡片）。返回 true 表示配对并连接成功。
Future<bool?> showPairingSheet(
  BuildContext context,
  LinkPeer? peer,
  LinkDirectory directory, {
  bool celebrate = true,
}) => _sheet<bool>(
  context,
  (_) => _PairingBody(peer: peer, directory: directory, celebrate: celebrate),
);

/// 互联页右上角 + 与设备列表底部的「手动配对」：附近列表里找不到时使用。
Future<void> showAddLinkSheet(BuildContext context, LinkDirectory directory) =>
    showPairingSheet(context, null, directory, celebrate: false);

class _PairingBody extends StatefulWidget {
  const _PairingBody({
    required this.peer,
    required this.directory,
    required this.celebrate,
  });
  final LinkPeer? peer;
  final LinkDirectory directory;
  final bool celebrate;

  @override
  State<_PairingBody> createState() => _PairingBodyState();
}

class _PairingBodyState extends State<_PairingBody> {
  final _link = TextEditingController();
  bool _busy = false;
  String? _error;

  /// 连上的电脑；非空时弹层换成连接动画。
  LinkPeer? _linked;

  bool get _manual => widget.peer == null;

  @override
  void initState() {
    super.initState();
    // iOS 读剪贴板会弹系统授权，只在 Android 上自动识别。
    if (defaultTargetPlatform == TargetPlatform.android) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _detectClipboard());
    }
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  static bool _isPairingLink(String text) {
    try {
      final target = LinkTarget.parse(text);
      return target.pairingId != null || target.token != null;
    } on FormatException {
      return false;
    }
  }

  Future<void> _detectClipboard() async {
    final String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    } on Object {
      return;
    }
    if (!mounted || text == null || _busy || _link.text.isNotEmpty) return;
    if (!_isPairingLink(text)) return;
    _link.text = text;
    await _submit();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    _link.text = text;
    await _submit();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = context.l10n;
    final text = _link.text.trim();
    final LinkTarget target;
    try {
      target = LinkTarget.parse(text);
      if (!_manual && target.pairingId == null && target.token == null) {
        throw const FormatException('Missing pairing credentials');
      }
    } on FormatException {
      setState(
        () =>
            _error = _manual ? l10n.computerAddressHint : l10n.linkPairNeedLink,
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.directory.add(text);
    if (!mounted) return;
    if (result == LinkAddResult.connected) {
      if (!widget.celebrate) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(
        () => _linked =
            widget.directory.connected ??
            widget.peer ??
            LinkPeer(
              id: target.origin.authority,
              name: target.origin.authority,
              kind: 'pc',
              state: PeerState.connected,
            ),
      );
      return;
    }
    final name = widget.peer?.name ?? target.origin.authority;
    setState(() {
      _busy = false;
      _error = switch (result) {
        LinkAddResult.localNetworkDenied => l10n.castLocalNetworkPermission,
        LinkAddResult.needsPairing when _manual => l10n.linkPairRequired,
        LinkAddResult.pairingRejected ||
        LinkAddResult.needsPairing => l10n.linkPairExpired,
        LinkAddResult.invalid =>
          _manual ? l10n.computerAddressHint : l10n.linkPairNeedLink,
        _ => l10n.deviceUnreachable(name),
      };
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: Motion.of(context, Motion.medium),
    curve: Motion.emphasized,
    alignment: Alignment.topCenter,
    child: AnimatedSwitcher(
      duration: Motion.of(context, Motion.medium),
      switchInCurve: Motion.emphasized,
      switchOutCurve: Motion.exit,
      child: switch (_linked) {
        final peer? => Padding(
          key: const ValueKey('linked'),
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
          child: LinkEstablished(
            peerIcon: linkPeerIcon(peer.kind),
            title: context.l10n.connected,
            subtitle: peer.name,
            onFinished: () => Navigator.of(context).pop(true),
          ),
        ),
        null => KeyedSubtree(
          key: const ValueKey('form'),
          child: _form(context),
        ),
      },
    ),
  );

  Widget _form(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(context, switch (widget.peer) {
          final peer? => l10n.pairWithDevice(peer.name),
          null => l10n.pairManually,
        }, _manual ? l10n.manualPairingInstructions : l10n.pairingInstructions),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: _Field(
                controller: _link,
                hint: _manual
                    ? '192.168.1.20:26789 · echo://pair?…'
                    : l10n.linkPairLinkHint,
                onSubmitted: (_) => _submit(),
              ),
            ),
            const SizedBox(width: 8),
            HubButton(
              label: l10n.linkPairPaste,
              icon: Icons.content_paste_rounded,
              onTap: _busy ? null : _paste,
            ),
          ],
        ),
        // 配对出错的说明展开淡入，换文字时淡入替换，清除后收起。
        Swap(
          resize: true,
          alignment: AlignmentDirectional.topStart,
          child: _error == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  key: ValueKey(_error),
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFFFF453A),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 18),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: _busy
              ? Row(
                  key: const ValueKey('busy'),
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: c.fg3,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.connecting,
                      style: TextStyle(fontSize: 14, color: c.fg2),
                    ),
                  ],
                )
              : Row(
                  key: const ValueKey('actions'),
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    HubButton(
                      label: l10n.cancel,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                    const SizedBox(width: 8),
                    HubButton(
                      label: _manual ? l10n.connect : l10n.pair,
                      filled: true,
                      onTap: _submit,
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// 设置里的「手动配对」：附近列表里找不到时，用电脑给的配对链接（扫码或粘贴），
/// 链接里带着电脑地址。
Future<void> pairManually(BuildContext context) async {
  final directory = ConnectedDevice.of(context).directory;
  if (directory == null) {
    showEchoToast(context, context.l10n.pairFromLinkTab);
    return;
  }
  await showPairingSheet(context, null, directory);
}

/// 已连接设备的菜单。真实会话传入 [actions]，样例模式只有断开与忘记。
Future<void> showPeerMenu(
  BuildContext context,
  LinkPeer peer,
  LinkDirectory directory, {
  LinkDeviceActions? actions,
}) => _sheet<void>(
  context,
  (sheet) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _title(sheet, peer.name, peer.address),
      const SizedBox(height: 12),
      for (final (icon, label, danger, action)
          in <(IconData, String, bool, VoidCallback)>[
            if (actions != null && actions.canSync && !actions.syncNeedsPairing)
              (
                Icons.sync_rounded,
                context.l10n.syncFavoritesAndPlaylists,
                false,
                actions.openCollectionSync,
              ),
            if (actions != null &&
                actions.canPersonalSync &&
                !actions.syncNeedsPairing)
              (
                Icons.history_rounded,
                context.l10n.linkPersonalSync,
                false,
                actions.openPersonalSync,
              ),
            if (actions != null && actions.canControl)
              (
                Icons.open_in_browser_rounded,
                context.l10n.linkWebRemote,
                false,
                () => actions.openWeb(bigScreen: false),
              ),
            (
              Icons.link_off_rounded,
              context.l10n.disconnectDevice,
              false,
              () => directory.disconnect(peer.id),
            ),
            (
              Icons.delete_outline_rounded,
              context.l10n.forgetDevice,
              true,
              () => directory.forget(peer.id),
            ),
          ])
        _MenuRow(
          icon: icon,
          label: label,
          danger: danger,
          onTap: () {
            Navigator.of(sheet).pop();
            action();
          },
        ),
    ],
  ),
);

/// 添加媒体服务器或网盘。
///
/// [prefill] 填入第一个地址字段（局域网发现或重新登录时）。返回 true 表示已添加。
Future<bool?> showAddSourceSheet(
  BuildContext context,
  SourceProvider p, {
  String? prefill,
}) => _sheet<bool>(
  context,
  (_) => _AddSourceBody(provider: p, host: context, prefill: prefill),
);

class _AddSourceBody extends StatefulWidget {
  const _AddSourceBody({
    required this.provider,
    required this.host,
    this.prefill,
  });
  final SourceProvider provider;
  final BuildContext host;
  final String? prefill;

  @override
  State<_AddSourceBody> createState() => _AddSourceBodyState();
}

class _AddSourceBodyState extends State<_AddSourceBody> {
  late final _fields = [
    for (final (i, _) in widget.provider.fields.indexed)
      TextEditingController(text: i == 0 ? widget.prefill : null),
  ];
  bool _testing = false;

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  bool _tested = false;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _tested = false;
    });
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    setState(() {
      _testing = false;
      _tested = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.provider;
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final oauth = p.browserSignIn;
    final auto = p.fields.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ProviderMark(mark: p.mark, hue: p.hue, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: _title(
                context,
                context.l10n.addNamedItem(p.name),
                switch (p.id) {
                  'subsonic' => l10n.hubSubsonicDetail,
                  'plex' => l10n.hubBrowserSignIn,
                  'upnp' => l10n.hubDiscoverServersDetail,
                  _ => sourceGroupLabel(l10n, p.group),
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (oauth)
          _BigOption(
            icon: Icons.open_in_browser_rounded,
            title: l10n.hubBrowserSignIn,
            subtitle: l10n.hubAccessTokenDetail,
            onTap: () {
              Navigator.of(context).pop(true);
              showEchoToast(widget.host, l10n.hubOpeningAuthorization(p.name));
            },
          )
        else if (auto)
          _BigOption(
            icon: Icons.radar_rounded,
            title: l10n.hubScanNetwork,
            subtitle: l10n.hubServersFound(2, 'MiniDLNA, Synology Media'),
            onTap: () {
              Navigator.of(context).pop(true);
              showEchoToast(widget.host, l10n.hubLanServerAdded);
            },
          )
        else ...[
          _FieldGroup(
            children: [
              for (final (i, f) in p.fields.indexed)
                _Field(
                  controller: _fields[i],
                  hint: switch (f) {
                    SourceField.address => l10n.cloudAddress,
                    SourceField.host => l10n.hubSourceHost,
                    SourceField.port => l10n.hubSourcePort,
                    SourceField.share => l10n.hubSourceShare,
                    SourceField.username => l10n.cloudUsername,
                    SourceField.password => l10n.cloudPassword,
                    SourceField.passwordOrKey => l10n.hubSourcePasswordOrKey,
                  },
                  obscure:
                      f == SourceField.password ||
                      f == SourceField.passwordOrKey,
                  bare: true,
                ),
            ],
          ),
          const SizedBox(height: 14),
          AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Motion.emphasized,
            child: !_tested
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle_rounded,
                          size: 16,
                          color: hubOnline,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            l10n.hubSampleConnectionResult(
                              '0.53.3',
                              l10n.trackCount(12408),
                            ),
                            style: TextStyle(fontSize: 12.5, color: c.fg2),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HubButton(
                label: _testing
                    ? l10n.hubTestingConnection
                    : l10n.cloudTestConnection,
                onTap: _testing ? null : _test,
              ),
              const SizedBox(width: 8),
              HubButton(
                label: context.l10n.add,
                filled: true,
                onTap: () {
                  Navigator.of(context).pop(true);
                  showEchoToast(widget.host, l10n.hubSyncStarted(p.name));
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

String sourceGroupLabel(AppLocalizations l10n, SourceGroup group) =>
    switch (group) {
      SourceGroup.mediaServer => l10n.navidromeServers,
      SourceGroup.localNetwork => l10n.hubLocalNetwork,
    };

class _Field extends StatelessWidget {
  const _Field({
    this.controller,
    required this.hint,
    this.obscure = false,
    this.onSubmitted,
    this.bare = false,
  });
  final TextEditingController? controller;
  final String hint;
  final bool obscure;
  final ValueChanged<String>? onSubmitted;

  /// 放进 [_FieldGroup] 时不画自己的底色。
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      height: bare ? 48 : 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.centerLeft,
      decoration: bare
          ? null
          : BoxDecoration(
              color: c.fg.withValues(alpha: .06),
              borderRadius: BorderRadius.circular(14),
            ),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        onSubmitted: onSubmitted,
        autocorrect: false,
        cursorColor: c.fg,
        style: TextStyle(fontSize: 15.5, color: c.fg),
        decoration: InputDecoration.collapsed(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 15.5, color: c.fg3),
        ),
      ),
    );
  }
}

/// 多个输入框合成一块，中间细线分隔，比一列独立灰块轻。
class _FieldGroup extends StatelessWidget {
  const _FieldGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: c.fg.withValues(alpha: .05),
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: Container(height: .5, color: c.hair),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _BigOption extends StatelessWidget {
  const _BigOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: ColoredBox(
        color: c.fg.withValues(alpha: .05),
        child: HubRow(
          leading: Icon(icon, size: 26, color: c.fg),
          title: title,
          subtitle: subtitle,
          trailing: Icon(Icons.chevron_right_rounded, color: c.fg3),
          onTap: onTap,
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final color = danger ? const Color(0xFFFF453A) : c.fg;
    return PressHighlight(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 21, color: color),
            const SizedBox(width: 14),
            Text(label, style: TextStyle(fontSize: 16, color: color)),
          ],
        ),
      ),
    );
  }
}
