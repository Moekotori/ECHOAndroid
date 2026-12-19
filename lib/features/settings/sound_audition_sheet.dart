import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/press_highlight.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../player/player_options.dart';
import 'output_sound_profiles.dart';
import 'settings_controller.dart';
import 'local_audio_capabilities.dart';

const _preview = bool.fromEnvironment('ECHO_PREVIEW');
const _current = '';
const _original = ' ';

bool get supportsSoundAudition => AppUpdates.isAndroid || _preview;

Future<void> openSoundAudition(
  BuildContext context,
  PlayerOptions? options, {
  bool headphoneOnly = false,
}) => showEchoSheet<void>(
  context,
  builder: (_) => _SoundAuditionSheet(options, headphoneOnly: headphoneOnly),
);

class _SoundAuditionSheet extends StatefulWidget {
  const _SoundAuditionSheet(this.options, {required this.headphoneOnly});

  final PlayerOptions? options;
  final bool headphoneOnly;

  @override
  State<_SoundAuditionSheet> createState() => _SoundAuditionSheetState();
}

class _SoundAuditionSheetState extends State<_SoundAuditionSheet> {
  late final _settings = SettingsScope.read(context);
  late final _player = PlayerScope.read(context);
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<DspSpectrumFrame?>? _frames;
  Timer? _keyboardHold;
  final _sides = [_current, _original];
  final _levels = <int, double>{};
  Map<String, Object>? _baseAudition;
  Object? _playbackKey;
  int? _held;
  int _skip = 0, _sampleCount = 0;
  double _power = 0;
  bool _foreground = true;

  bool get _demo => _preview && !_player.isNative;
  bool get _direct =>
      _player.audioOutput == LocalAudioOutput.bitPerfect ||
      localDspBypassed(_settings);
  bool get _local => widget.options?.target.isLocal ?? true;
  bool get _enabled => _foreground && _player.playing && !_direct && _local;
  Object get _source => (
    _player.track?.id,
    _player.nativeState.audioRouteKey,
    _player.audioOutput,
    widget.options?.target.id,
  );

  @override
  void initState() {
    super.initState();
    final appState = WidgetsBinding.instance.lifecycleState;
    _foreground = appState == null || appState == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        _playbackChanged();
      },
    );
    _playbackKey = _source;
    _player.addListener(_playbackChanged);
    widget.options?.addListener(_playbackChanged);
  }

  void _playbackChanged() {
    final source = _source;
    if (!_enabled || source != _playbackKey) {
      _end();
      _levels.clear();
    }
    _playbackKey = source;
    if (mounted) setState(() {});
  }

  Future<void> _choose(int side) async {
    _end();
    final l = context.l10n;
    final profiles = OutputSoundProfiles(_settings);
    final choice = await showChoiceSheet(
      context,
      title: side == 0 ? 'A' : 'B',
      selected: _sides[side],
      optionLabel: (name) => _label(l, name),
      options: [
        for (final name in [_current, _original, ...profiles.names])
          if (name != _sides[1 - side]) (name, null),
      ],
    );
    if (choice == null || !mounted || choice == _sides[side]) return;
    setState(() {
      _sides[side] = choice;
      _levels.remove(side);
    });
  }

  String _label(AppLocalizations l, String name) => switch (name) {
    _current => l.soundAuditionCurrent,
    _original => l.soundAuditionOriginal,
    _ => name,
  };

  double _attenuation(int side) {
    final own = _levels[side], other = _levels[1 - side];
    if (own == null || other == null) return 0;
    return (own - other).clamp(0, 12).toDouble();
  }

  void _send(int side) {
    final values = _baseAudition!;
    final volume = (values['pcmVolume']! as num).toDouble();
    _settings.soundAudition = {
      ...values,
      'pcmVolume': math.max(-60, volume - _attenuation(side)).toDouble(),
    };
  }

  void _begin(int side) {
    if (!_enabled || _held != null) return;
    final profiles = OutputSoundProfiles(_settings);
    final name = _sides[side];
    _baseAudition = widget.headphoneOnly
        ? {
            ...profiles.auditionValues(_current),
            if (side == 1) 'headphoneOn': false,
          }
        : name == _original
        ? profiles.originalAuditionValues
        : profiles.auditionValues(name);
    _skip = 3;
    _sampleCount = 0;
    _power = 0;
    setState(() => _held = side);
    _send(side);
    if (_demo) {
      setState(() => _levels[side] = side == 0 ? 2 : -1);
      _send(side);
      return;
    }
    if (!_levels.containsKey(side)) {
      _frames = watchDspSpectrum().listen(_measure, onError: (Object _) {});
    }
  }

  void _stopMeasuring() {
    unawaited(_frames?.cancel());
    _frames = null;
  }

  void _measure(DspSpectrumFrame? frame) {
    final side = _held;
    if (side == null ||
        !_settings.soundAuditionApplied ||
        _levels.containsKey(side)) {
      return;
    }
    if (_skip > 0) {
      _skip--;
      return;
    }
    final input = frame?.inputRmsDbfs, output = frame?.outputRmsDbfs;
    if (input == null ||
        output == null ||
        !input.isFinite ||
        !output.isFinite ||
        input < -50 ||
        output < -70) {
      return;
    }
    // Normalize by the same window's input energy to reduce the effect of
    // changes in the music while auditioning. Only the louder side is reduced.
    _power += math.pow(10, (output - input).clamp(-60, 60) / 10).toDouble();
    if (++_sampleCount < 4) return;
    _stopMeasuring();
    setState(
      () => _levels[side] = 10 * math.log(_power / _sampleCount) / math.ln10,
    );
    if (_attenuation(side) > .05) _send(side);
  }

  void _end([int? side]) {
    if (_held == null || (side != null && _held != side)) return;
    _keyboardHold?.cancel();
    _stopMeasuring();
    setState(() => _held = null);
    _settings.soundAudition = null;
    _baseAudition = null;
  }

  void _activate(int side) {
    if (_held == side) {
      _end(side);
      return;
    }
    _end();
    _begin(side);
    if (_held == side) {
      _keyboardHold = Timer(const Duration(seconds: 2), () => _end(side));
    }
  }

  @override
  void dispose() {
    _player.removeListener(_playbackChanged);
    widget.options?.removeListener(_playbackChanged);
    _lifecycle.dispose();
    _keyboardHold?.cancel();
    _stopMeasuring();
    // The notifier can rebuild the route underneath this sheet.
    final settings = _settings;
    final audition = settings.soundAudition;
    if (_held != null && audition != null) {
      scheduleMicrotask(() {
        if (identical(audition, settings.soundAudition)) {
          settings.soundAudition = null;
        }
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final settings = SettingsScope.of(context);
    final status = switch ((
      _local,
      _direct,
      _player.playing,
      settings.dspFailed,
    )) {
      (false, _, _, _) => l.soundAuditionLocalOnly,
      (_, true, _, _) => l.signalSpectrumDirect,
      (_, _, false, _) => l.signalSpectrumPaused,
      (_, _, _, true) => l.dspApplyFailed,
      _ when _levels.length == 2 => l.soundAuditionMatched,
      _ => l.soundAuditionMeasure,
    };
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      child: SheetFrame(
        title: l.soundAudition,
        note: l.soundAuditionHint,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var side = 0; side < 2; side++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: PressHighlight(
                              onTap: widget.headphoneOnly
                                  ? null
                                  : () => _choose(side),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      side == 0 ? 'A' : 'B',
                                      style: TextStyle(color: c.fg2),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        widget.headphoneOnly
                                            ? side == 0
                                                  ? l.hpAuditionCorrected
                                                  : l.hpAuditionUncorrected
                                            : _label(l, _sides[side]),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (!widget.headphoneOnly)
                                      const Icon(
                                        Icons.expand_more_rounded,
                                        size: 18,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          _HoldButton(
                            label: l.itemSummary(
                              side == 0 ? 'A' : 'B',
                              l.eqHoldToCompare,
                            ),
                            text: _held == side
                                ? l.nowPlaying
                                : l.eqHoldToCompare,
                            onActivate: _enabled ? () => _activate(side) : null,
                            onDown: _enabled ? () => _begin(side) : null,
                            onUp: () => _end(side),
                            held: _held == side,
                          ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      status,
                      style: TextStyle(color: c.fg2, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HoldButton extends StatelessWidget {
  const _HoldButton({
    required this.label,
    required this.text,
    required this.onActivate,
    required this.onDown,
    required this.onUp,
    required this.held,
  });

  final String label, text;
  final VoidCallback? onActivate, onDown;
  final VoidCallback onUp;
  final bool held;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return FocusableActionDetector(
      enabled: onActivate != null,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => onActivate?.call(),
        ),
      },
      child: Semantics(
        button: true,
        enabled: onActivate != null,
        selected: held,
        label: label,
        onTap: onActivate,
        excludeSemantics: true,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTapDown: onDown == null ? null : (_) => onDown!(),
          onTapUp: (_) => onUp(),
          onTapCancel: onUp,
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: held ? c.fg : c.surfaceHigh,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Text(
              text,
              style: TextStyle(
                color: held ? c.bg : (onActivate != null ? c.fg : c.fg3),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
