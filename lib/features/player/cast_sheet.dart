import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show StandardMessageCodec;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/toast.dart';
import '../connect/hub/cast_outputs.dart';
import '../settings/local_audio_capabilities.dart';
import 'player_options.dart';
import 'player_sheet.dart';
import '../../l10n/localization.dart';

/// 「播放到」：选择本机、一台 Echo Link 电脑或局域网 DLNA / Chromecast。
/// 投送后由对方输出，手机变成遥控器。
void showCastSheet(
  BuildContext context,
  PlayerOptions options, {
  required VoidCallback onOpenLink,
  String? computerName,
  VoidCallback? onCastComputer,
  VoidCallback? onCastQueue,
  bool canLanCast = false,
}) {
  final onlyLocal = options.targets.length == 1 && onCastComputer == null;
  showPlayerSheet<void>(
    context,
    title: context.l10n.playTo,
    subtitle: onlyLocal && options.lanCast == null && !isIosAudioHost
        ? context.l10n.connectComputerToCast
        : context.l10n.castDetail,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CastList(options: options),
        if (isIosAudioHost)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: SizedBox.square(
              dimension: 46,
              child: UiKitView(
                key: ValueKey(Theme.of(context).brightness),
                viewType: 'app.echo.platform/route-picker',
                creationParams: {
                  'dark': Theme.of(context).brightness == Brightness.dark,
                },
                creationParamsCodec: const StandardMessageCodec(),
              ),
            ),
            title: Text(context.l10n.iosRoutePicker),
          ),
        if (options.lanCast case final lan?)
          _LanCastList(cast: lan, canCast: canLanCast),
        if (onCastComputer != null && computerName != null)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.computer),
            title: Text(computerName),
            subtitle: Text(context.l10n.linkCastTrack),
            onTap: () {
              Navigator.of(context).pop();
              onCastComputer();
            },
          ),
        if (onCastQueue != null && computerName != null)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.queue_music_rounded),
            title: Text(context.l10n.linkCastQueue),
            subtitle: Text(computerName),
            onTap: () {
              Navigator.of(context).pop();
              onCastQueue();
            },
          ),
        if (onlyLocal)
          PressHighlight(
            semanticLabel: context.l10n.openLink,
            onTap: () {
              Navigator.of(context).pop();
              onOpenLink();
            },
            child: SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.l10n.openLink,
                        style: TextStyle(
                          fontSize: 15.5,
                          color: EchoColors.of(context).fg,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: EchoColors.of(context).fg3,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _CastList extends StatefulWidget {
  const _CastList({required this.options});
  final PlayerOptions options;

  @override
  State<_CastList> createState() => _CastListState();
}

class _CastListState extends State<_CastList> {
  String? _connecting;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _pick(CastTarget t) {
    if (!t.available || t.needsPairing) return;
    EchoHaptics.selectionClick(context);
    if (t.isLocal) {
      widget.options.target = t;
      if (widget.options.lanCast case final lan? when lan.active != null) {
        unawaited(lan.stop());
      }
      _close();
      return;
    }
    // 样例：先显示正在连接，再切过去。
    setState(() => _connecting = t.id);
    _timer = Timer(const Duration(milliseconds: 700), () {
      widget.options.target = t;
      if (mounted) setState(() => _connecting = null);
      _close();
    });
  }

  void _close() {
    _timer = Timer(const Duration(milliseconds: 260), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.options, widget.options.lanCast]),
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final t in widget.options.targets)
          _TargetRow(
            target: t,
            selected:
                widget.options.target.id == t.id &&
                widget.options.lanCast?.active == null,
            connecting: _connecting == t.id,
            onTap: () => _pick(t),
          ),
      ],
    ),
  );
}

/// 局域网 DLNA / Chromecast：弹层打开时搜索，关闭时停止。选中后把本机播放队列投过去。
class _LanCastList extends StatefulWidget {
  const _LanCastList({required this.cast, required this.canCast});
  final CastOutputs cast;
  final bool canCast;

  @override
  State<_LanCastList> createState() => _LanCastListState();
}

class _LanCastListState extends State<_LanCastList> {
  String? _connecting;
  late final VoidCallback _stopDiscovery;

  @override
  void initState() {
    super.initState();
    _stopDiscovery = widget.cast.startDiscovery();
  }

  @override
  void dispose() {
    _stopDiscovery();
    super.dispose();
  }

  Future<void> _pick(LanRenderer r) async {
    final cast = widget.cast;
    if (cast.busy || cast.active?.renderer.id == r.id) return;
    final navigator = Navigator.of(context);
    if (!widget.canCast && cast.active == null) {
      showEchoToast(context, context.l10n.castUnsupportedSource);
      return;
    }
    EchoHaptics.selectionClick(context);
    setState(() => _connecting = r.id);
    final error = await cast.castTo(r);
    if (!mounted) return;
    setState(() => _connecting = null);
    if (error != null) {
      showEchoToast(context, castErrorLabel(context, error, r.name));
      return;
    }
    showEchoToast(context, context.l10n.outputSwitched(r.name));
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.cast,
    builder: (context, _) {
      final cast = widget.cast;
      final c = EchoColors.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in cast.devices)
            _TargetRow(
              key: ValueKey('lan:${r.id}'),
              target: CastTarget(
                id: 'lan:${r.id}',
                name: r.name,
                detail: [
                  r.kind == 'chromecast' ? 'Chromecast' : 'DLNA',
                  ?r.model,
                  ?r.host,
                ].join(' · '),
                icon: r.kind == 'chromecast'
                    ? Icons.cast_rounded
                    : Icons.speaker_group_rounded,
              ),
              selected: cast.active?.renderer.id == r.id,
              connecting: _connecting == r.id,
              onTap: () => _pick(r),
            ),
          if (cast.devices.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Row(
                children: [
                  if (cast.scanning) ...[
                    SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: c.fg3,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      cast.permissionRequired
                          ? context.l10n.castLocalNetworkPermission
                          : cast.scanning
                          ? context.l10n.castSearching
                          : context.l10n.castNoRenderers,
                      style: TextStyle(fontSize: 13, color: c.fg3),
                    ),
                  ),
                  if (!cast.scanning)
                    TextButton(
                      onPressed: cast.permissionRequired
                          ? () => requestCastNetworkAccess(context, cast)
                          : cast.scan,
                      child: Text(
                        cast.permissionRequired
                            ? context.l10n.permissions
                            : context.l10n.rescan,
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({
    super.key,
    required this.target,
    required this.selected,
    required this.connecting,
    required this.onTap,
  });
  final CastTarget target;
  final bool selected, connecting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = c.fg;
    final enabled = target.available;
    final fg = enabled ? c.fg : c.fg3;
    return PressHighlight(
      semanticLabel: target.displayName(context.l10n),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
        child: Row(
          children: [
            AnimatedContainer(
              duration: Motion.of(context, Motion.medium),
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: selected
                    ? ink.withValues(alpha: .14)
                    : c.fg.withValues(alpha: enabled ? .06 : .03),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(target.icon, size: 23, color: selected ? ink : fg),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    target.displayName(context.l10n),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? ink : fg,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    connecting
                        ? context.l10n.connecting
                        : target.displayDetail(context.l10n),
                    style: TextStyle(fontSize: 12.5, color: c.fg3),
                  ),
                ],
              ),
            ),
            if (connecting)
              SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: c.fg2),
              )
            else if (target.needsPairing)
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.fg,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  context.l10n.pair,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: c.bg,
                  ),
                ),
              )
            else
              AnimatedScale(
                scale: selected ? 1 : .5,
                duration: Motion.of(context, Motion.medium),
                curve: Motion.springOf(context),
                child: AnimatedOpacity(
                  opacity: selected ? 1 : 0,
                  duration: Motion.of(context, Motion.fast),
                  child: Icon(Icons.check_rounded, size: 22, color: ink),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
