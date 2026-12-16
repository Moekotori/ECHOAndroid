import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../player/player_options.dart';
import '../settings/equalizer_presets.dart';
import '../settings/settings_controller.dart';

Future<void> openBalanceTest(BuildContext context) {
  final options = PlayerOptionsScope.maybeOf(context);
  return showEchoSheet<void>(
    context,
    builder: (_) => _BalanceTestSheet(options: options),
  );
}

class _BalanceTestSheet extends StatefulWidget {
  const _BalanceTestSheet({required this.options});

  final PlayerOptions? options;

  @override
  State<_BalanceTestSheet> createState() => _BalanceTestSheetState();
}

class _BalanceTestSheetState extends State<_BalanceTestSheet> {
  late final _player = PlayerScope.read(context);
  late final _settings = SettingsScope.read(context);
  ChannelTestTone? _tone;
  late final AppLifecycleListener _lifecycle;
  late double _balance = _settings.number('balance').clamp(-1.0, 1.0);
  String? _route;
  ChannelTestMode? _active;
  Timer? _end, _gain;
  int _request = 0;
  bool _foreground = true, _failed = false;

  bool get _exclusive =>
      _player.isNative && (_player.exclusive || _settings.flag('usbExclusive'));
  bool get _playing => _player.isNative && _player.playing;
  bool get _casting => widget.options?.target.isLocal == false;
  bool get _canPlay => _foreground && !_exclusive && !_playing && !_casting;

  ChannelTestGains _gains(ChannelTestMode mode) => channelTestGains(
    mode,
    _balance,
    constantPower: _settings.flag('channelConstantPower'),
  );

  @override
  void initState() {
    super.initState();
    _route = _player.nativeState.audioRouteKey;
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        _onOutputChanged();
      },
    );
    _player.addListener(_onOutputChanged);
    _settings.addListener(_onOutputChanged);
    widget.options?.addListener(_onOutputChanged);
  }

  void _onOutputChanged() {
    final route = _player.nativeState.audioRouteKey;
    if (!_canPlay || route != _route) _stop();
    if (route != _route) {
      _balance = _settings.number('balance').clamp(-1.0, 1.0);
    }
    _route = route;
    if (mounted) setState(() {});
  }

  Future<void> _play(ChannelTestMode mode) async {
    if (!_canPlay) return;
    if (_active == mode) {
      _stop();
      return;
    }
    _end?.cancel();
    _gain?.cancel();
    _gain = null;
    final request = ++_request;
    setState(() {
      _active = mode;
      _failed = false;
    });
    try {
      await (_tone ??= ChannelTestTone(
        onInterrupted: _interrupted,
      )).play(mode, _gains(mode));
      if (!mounted || request != _request) return;
      _end = Timer(mode.duration, _stop);
    } catch (_) {
      if (mounted && request == _request) _reportFailure();
    }
  }

  void _reportFailure() {
    _stop();
    setState(() => _failed = true);
  }

  void _interrupted() {
    if (!mounted) return;
    _clearPlayback();
    setState(() {});
  }

  void _clearPlayback() {
    _request++;
    _end?.cancel();
    _gain?.cancel();
    _gain = null;
    _active = null;
  }

  void _stop() {
    if (_active == null) return;
    _clearPlayback();
    unawaited(_tone?.stop().onError<Object>((_, _) {}));
    if (mounted) setState(() {});
  }

  void _setBalance(double value) {
    setState(() => _balance = value);
    if (_active != ChannelTestMode.center) return;
    _gain ??= Timer(const Duration(milliseconds: 32), () async {
      _gain = null;
      final request = _request;
      try {
        await _tone?.setGains(_gains(ChannelTestMode.center));
      } catch (_) {
        if (mounted && request == _request) _reportFailure();
      }
    });
  }

  void _apply() {
    _stop();
    _settings.setAll({'balance': _balance, 'channelRoutingOn': true});
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _player.removeListener(_onOutputChanged);
    _settings.removeListener(_onOutputChanged);
    widget.options?.removeListener(_onOutputChanged);
    _clearPlayback();
    unawaited(_tone?.close().onError<Object>((_, _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final status = switch ((_exclusive, _casting, _playing, _failed)) {
      (true, _, _, _) => l.channelTestExclusive,
      (_, true, _, _) => l.channelTestCasting,
      (_, _, true, _) => l.channelTestPauseMusic,
      (_, _, _, true) => l.channelTestError,
      _ when _active == null => l.channelTestHint,
      _ => l.channelTestPlaying,
    };
    final canApply =
        !_exclusive &&
        !_casting &&
        (_balance != _settings.number('balance') ||
            !_settings.flag('channelRoutingOn'));
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _stop();
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: SheetFrame(
          title: l.channelTest,
          note: _player.nativeState.audioRouteName ?? l.systemOutput,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        for (final mode in ChannelTestMode.values) ...[
                          if (mode != ChannelTestMode.left)
                            const SizedBox(width: 8),
                          Expanded(
                            child: _ToneButton(
                              label: switch (mode) {
                                ChannelTestMode.left => l.channelLeftOnly,
                                ChannelTestMode.center => l.centered,
                                ChannelTestMode.right => l.channelRightOnly,
                              },
                              side: switch (mode) {
                                ChannelTestMode.left => 'L',
                                ChannelTestMode.center => null,
                                ChannelTestMode.right => 'R',
                              },
                              active: _active == mode,
                              onTap: _canPlay ? () => _play(mode) : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        status,
                        style: TextStyle(color: c.fg2, fontSize: 13),
                      ),
                    ),
                    if (_playing && !_exclusive && !_casting)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SheetButton(
                          label: l.pause,
                          onTap: _player.toggle,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(l.balance, style: TextStyle(color: c.fg)),
                        ),
                        Text(
                          formatBalance(_balance, l),
                          style: TextStyle(color: c.fg2),
                        ),
                      ],
                    ),
                    Slider(
                      value: _balance,
                      min: -1,
                      max: 1,
                      divisions: 200,
                      semanticFormatterCallback: (value) =>
                          formatBalance(value, l),
                      onChanged: _exclusive || _casting ? null : _setBalance,
                    ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SheetButton(
                          label: l.restoreCenter,
                          onTap: _balance == 0 || _exclusive || _casting
                              ? null
                              : () => _setBalance(0),
                        ),
                        SheetButton(
                          label: l.channelTestApply,
                          primary: true,
                          onTap: canApply ? _apply : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToneButton extends StatelessWidget {
  const _ToneButton({
    required this.label,
    required this.side,
    required this.active,
    required this.onTap,
  });

  final String label;
  final String? side;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final target = active ? c.bg : (onTap == null ? c.fg3 : c.fg);
    final duration = Motion.of(context, Motion.fast);
    return Semantics(
      selected: active,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        // 正在播放的声道按钮底色与字色渐变切换。
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: active ? c.fg : c.surfaceHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: target),
            duration: duration,
            builder: (context, value, _) {
              final ink = value ?? target;
              return Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 4,
                ),
                child: Column(
                  children: [
                    SizedBox(
                      height: 24,
                      child: side != null
                          ? Text(
                              side!,
                              style: TextStyle(
                                color: ink,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            )
                          : Icon(
                              Icons.headphones_rounded,
                              color: ink,
                              size: 22,
                            ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: ink, fontSize: 12),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
