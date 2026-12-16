import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/glass.dart';
import '../../../design/motion.dart';
import '../../../design/segmented_switch.dart';
import '../../../design/swap.dart';
import '../../../design/toast.dart';
import '../../../l10n/localization.dart';
import '../../settings/settings_scaffold.dart';
import '../remote_controller.dart';
import 'dsp_workbench.dart';

typedef DspRead = Future<LinkDspState> Function({Future<void>? abort});
typedef DspEdit =
    Future<LinkDspState> Function(
      String target,
      LinkDspChange change, {
      Future<void>? abort,
    });

class PcDspPage extends StatefulWidget {
  PcDspPage.live({
    super.key,
    required this.deviceName,
    required this.remote,
    required CompanionSession session,
  }) : session = session,
       read = session.readDsp,
       edit = session.editDsp;

  const PcDspPage.sample({
    super.key,
    required this.deviceName,
    required this.read,
    required this.edit,
  }) : remote = null,
       session = null;

  final String deviceName;
  final RemoteController? remote;
  final CompanionSession? session;
  final DspRead read;
  final DspEdit edit;

  @override
  State<PcDspPage> createState() => _PcDspPageState();
}

enum _Notice { read, write, pairing }

class _PcDspPageState extends State<PcDspPage> with WidgetsBindingObserver {
  LinkDspState? _state;
  _Notice? _notice;
  Completer<void>? _request;
  Timer? _poll;
  bool _applying = false;
  bool _refreshing = false;
  bool _foreground = true;
  int _tab = 0;
  late bool _wasOnline;
  late bool _wasPlaying;

  bool get _online =>
      widget.remote == null ||
      identical(widget.remote!.companion, widget.session) &&
          widget.remote!.connectedDevice?.canControlDsp == true;
  bool get _playing => widget.remote?.connectedPlayback?.playing == true;
  bool get _visible => _foreground && ModalRoute.isCurrentOf(context) != false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasOnline = _online;
    _wasPlaying = _playing;
    widget.remote?.addListener(_connectionChanged);
    unawaited(_load());
    if (widget.remote != null) {
      _poll = Timer.periodic(const Duration(seconds: 4), (_) {
        if (_visible &&
            (_playing && _notice == null || _notice == _Notice.read)) {
          unawaited(_load());
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.remote?.removeListener(_connectionChanged);
    _poll?.cancel();
    _cancel();
    super.dispose();
  }

  void _cancel() {
    _request?.complete();
    _request = null;
  }

  void _connectionChanged() {
    final online = _online;
    final playing = _playing;
    if (online == _wasOnline && playing == _wasPlaying) return;
    final onlineChanged = online != _wasOnline;
    _wasOnline = online;
    _wasPlaying = playing;
    if (onlineChanged) {
      _cancel();
      setState(() {
        _applying = false;
        _refreshing = false;
        _state = null;
        _notice = null;
      });
    }
    if (online && _visible) unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground && _visible) unawaited(_load());
  }

  Future<void> _load({bool interactive = false}) async {
    if (!_online || _request != null) return;
    final request = _request = Completer<void>();
    if (interactive) setState(() => _refreshing = true);
    try {
      final state = await widget.read(abort: request.future);
      if (!mounted || _request != request || !_online) return;
      setState(() {
        _state = state;
        _notice = null;
      });
    } on Object catch (error) {
      if (!mounted || _request != request || !_online) return;
      setState(() {
        _notice = error is LinkException && error.authorizationRejected
            ? _Notice.pairing
            : _Notice.read;
      });
    } finally {
      if (_request == request) {
        _request = null;
        if (mounted && _refreshing) setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _apply(String target, LinkDspChange change) async {
    if (!_online ||
        !_foreground ||
        _applying ||
        _refreshing ||
        _state?.target != target ||
        _notice != null) {
      return;
    }
    _cancel();
    final request = _request = Completer<void>();
    setState(() => _applying = true);
    var reloadOutput = false;
    try {
      final state = await widget.edit(target, change, abort: request.future);
      if (!mounted || _request != request || !_online) return;
      setState(() => _state = state);
    } on Object catch (error) {
      if (!mounted || _request != request || !_online) return;
      reloadOutput =
          error is LinkException && error.code == 'dsp_output_changed';
      setState(() {
        _notice = switch (error) {
          LinkException() when error.authorizationRejected => _Notice.pairing,
          _ => _Notice.write,
        };
      });
    } finally {
      if (mounted && _request == request) {
        _request = null;
        setState(() => _applying = false);
      }
    }
    if (reloadOutput) {
      await _load();
      if (mounted && _notice == null && _state?.target != target) {
        showEchoToast(context, context.l10n.pcDspOutputChanged);
      }
    }
  }

  void _retry() {
    if (_notice == _Notice.pairing ||
        widget.remote?.requiresPairing == true ||
        !identical(widget.remote?.companion, widget.session)) {
      Navigator.of(context).maybePop();
    } else if (_online) {
      unawaited(_load(interactive: true));
    } else {
      widget.remote?.refresh();
    }
  }

  Widget _content(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 18),
  }) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620),
      child: Padding(padding: padding, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final state = _state;
    final notice = !_online
        ? widget.remote?.requiresPairing == true
              ? l10n.pcDspRePair
              : l10n.pcDspDisconnected
        : switch (_notice) {
            _Notice.read => l10n.pcDspReadFailed,
            _Notice.write => l10n.pcDspWriteFailed,
            _Notice.pairing => l10n.pcDspRePair,
            null => null,
          };
    final reconnect =
        _notice == _Notice.pairing ||
        widget.remote?.requiresPairing == true ||
        !identical(widget.remote?.companion, widget.session);
    final busy = _applying || _refreshing || state == null && notice == null;
    final status = _applying
        ? l10n.pcDspApplying
        : busy
        ? l10n.pcDspRefresh
        : widget.remote == null
        ? l10n.pcDspPreview
        : notice == null
        ? (_playing ? l10n.pcDspSynced : l10n.connected)
        : null;
    final statusColor = notice != null
        ? c.tintInk(33)
        : busy || widget.remote == null
        ? c.fg2
        : c.tintInk(156);
    final hasTabs = state != null && state.modules.isNotEmpty;
    final alert = notice == null
        ? null
        : GlassCard(
            radius: 16,
            color: Color.alphaBlend(
              statusColor.withValues(alpha: .12),
              c.surface,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 7, 6),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    color: statusColor,
                    size: 19,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Semantics(liveRegion: true, child: Text(notice)),
                  ),
                  TextButton(
                    onPressed: busy ? null : _retry,
                    child: Text(
                      reconnect
                          ? MaterialLocalizations.of(context).backButtonTooltip
                          : l10n.retry,
                    ),
                  ),
                ],
              ),
            ),
          );
    return Material(
      type: MaterialType.transparency,
      child: LargeTitleScaffold(
        title: l10n.pcDspTitle,
        onBack: () => Navigator.of(context).maybePop(),
        slivers: [
          SliverToBoxAdapter(
            child: _content(
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: GlassCard(
                  radius: 18,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 5, 8),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: c.tintInk(257).withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.desktop_windows_rounded,
                            size: 18,
                            color: c.tintInk(257),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.deviceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (status != null)
                                Text(
                                  status,
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (busy)
                          const SizedBox(
                            width: 48,
                            height: 48,
                            child: Center(
                              child: SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        else
                          IconButton(
                            tooltip: l10n.pcDspRefresh,
                            onPressed: reconnect ? null : _retry,
                            icon: const Icon(Icons.refresh_rounded, size: 21),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (hasTabs || alert != null)
            PinnedHeaderSliver(
              child: ColoredBox(
                color: c.bg,
                child: _content(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 提醒卡出现、消失时展开收起，换提醒文字时淡入替换。
                      Swap(
                        resize: true,
                        alignment: Alignment.topCenter,
                        child: alert == null
                            ? const SizedBox(width: double.infinity)
                            : Padding(
                                key: ValueKey(notice),
                                padding: const EdgeInsets.only(bottom: 7),
                                child: alert,
                              ),
                      ),
                      if (hasTabs)
                        Builder(
                          builder: (tabsContext) => SegmentedSwitch(
                            segments: [
                              (l10n.pcDspEqTab, null),
                              (l10n.pcDspModules, null),
                            ],
                            index: _tab,
                            onChanged: (value) {
                              if (_tab == value) return;
                              setState(() => _tab = value);
                              final position = Scrollable.of(
                                tabsContext,
                              ).position;
                              if (position.pixels >
                                  position.minScrollExtent + 1) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (tabsContext.mounted) {
                                    position.jumpTo(position.minScrollExtent);
                                  }
                                });
                              }
                            },
                          ),
                        ),
                      const SizedBox(height: 5),
                      // 细条位置常驻 2 像素，忙碌进度只淡入淡出，不推动下方内容。
                      Swap(
                        duration: Motion.fast,
                        child: busy
                            ? LinearProgressIndicator(
                                key: const ValueKey('busy'),
                                minHeight: 2,
                                color: c.tintInk(257),
                                backgroundColor: c.line,
                                semanticsLabel: status,
                              )
                            : const SizedBox(height: 2),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 9),
                ),
              ),
            ),
          if (state != null)
            SliverToBoxAdapter(
              child: _content(
                DspWorkbench(
                  key: ValueKey(state.target),
                  state: state,
                  showModules: _tab == 1,
                  onEdit: _online && !busy && _notice == null
                      ? (change) => _apply(state.target, change)
                      : null,
                ),
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              ),
            ),
        ],
      ),
    );
  }
}
