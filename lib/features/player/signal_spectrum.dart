import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/pressable.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';

class SignalSpectrum extends StatefulWidget {
  const SignalSpectrum({
    super.key,
    required this.playing,
    required this.direct,
    required this.preview,
    this.sourceKey,
  });

  final bool playing, direct, preview;
  final Object? sourceKey;

  @override
  State<SignalSpectrum> createState() => _SignalSpectrumState();
}

class _SignalSpectrumState extends State<SignalSpectrum> {
  late final AppLifecycleListener _lifecycle;
  final _feed = _SpectrumFeed();
  var _foreground = true;
  var _visible = false;
  var _open = false;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        _syncFeed();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _syncFeed();
  }

  @override
  void didUpdateWidget(SignalSpectrum old) {
    super.didUpdateWidget(old);
    if (widget.sourceKey != old.sourceKey) _feed.reset();
    if (widget.preview != old.preview) _feed.stop();
    _syncFeed();
  }

  // 采集跟随可见性，不能等淡出动画销毁子树。锁屏时可能没有下一帧。
  void _syncFeed() {
    if (_open && _visible && _foreground && widget.playing && !widget.direct) {
      _feed.start(widget.preview);
    } else {
      _feed.stop();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          onTap: () {
            setState(() => _open = !_open);
            _syncFeed();
          },
          child: Semantics(
            expanded: _open,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, size: 20, color: c.fg2),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.signalSpectrum,
                      style: TextStyle(
                        color: c.fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ExpandArrow(open: _open, size: 20, color: c.fg2),
                ],
              ),
            ),
          ),
        ),
        ExpandReveal(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            // 直通、暂停、等待与实时频谱之间淡入淡出，高度一并过渡。
            child: Swap(
              resize: true,
              child: switch ((widget.direct, widget.playing, _visible)) {
                (true, _, _) => _SpectrumNote(
                  l10n.signalSpectrumDirect,
                  key: const ValueKey('direct'),
                ),
                (_, false, _) => _SpectrumNote(
                  l10n.signalSpectrumPaused,
                  key: const ValueKey('paused'),
                ),
                (_, _, false) => _SpectrumNote(
                  l10n.signalSpectrumWaiting,
                  key: const ValueKey('waiting'),
                ),
                _ => ListenableBuilder(
                  key: const ValueKey('feed'),
                  listenable: _feed,
                  builder: (context, _) => _feed.build(context, widget.preview),
                ),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _SpectrumFeed extends ChangeNotifier {
  StreamSubscription<DspSpectrumFrame?>? _frames;
  DspSpectrumFrame? _frame;
  double? _clippedPeak;
  double _previewGain = 0;
  bool _failed = false;
  int _settling = 0;

  void start(bool preview) {
    _frames ??=
        (preview
                ? Stream<DspSpectrumFrame?>.periodic(
                    const Duration(milliseconds: 100),
                    (tick) => _previewFrame(tick, _previewGain),
                  )
                : watchDspSpectrum())
            .listen(
              _onFrame,
              onError: (Object _) {
                _failed = true;
                notifyListeners();
              },
            );
  }

  void _onFrame(DspSpectrumFrame? frame) {
    _frame = frame;
    _failed = false;
    if (_settling > 0) {
      _settling--;
      notifyListeners();
      return;
    }
    final peak = frame?.outputPeakDbfs;
    if (frame != null &&
        frame.clippedSamples > 0 &&
        peak != null &&
        peak.isFinite &&
        peak > 0) {
      _clippedPeak = math.max(_clippedPeak ?? 0, peak);
    }
    notifyListeners();
  }

  void reset() {
    _frame = null;
    _clippedPeak = null;
    _failed = false;
    _settling = 3;
  }

  void stop() {
    if (_frames == null) return;
    unawaited(_frames?.cancel());
    _frames = null;
    _frame = null;
    _clippedPeak = null;
    _failed = false;
    _settling = 0;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  Widget build(BuildContext context, bool preview) {
    final l = context.l10n;
    final settings = SettingsScope.maybeOf(context);
    final gain = settings?.number('pcmVolume');
    _previewGain = gain ?? 0;
    if (_failed) return _SpectrumNote(l.signalSpectrumUnavailable);
    final frame = _frame;
    if (frame == null) return _SpectrumNote(l.signalSpectrumWaiting);
    final peak = _clippedPeak;
    // Round up to a half-dB step and leave 1 dB of sample-peak headroom.
    // This change goes through the existing PCM gain, so recheck after applying.
    final target = (gain == null || peak == null)
        ? null
        : math.max(-60.0, gain - ((peak + 1) * 2).ceil() / 2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SpectrumChart(frame: frame, preview: preview),
        if (target != null &&
            target < gain! &&
            !settings!.dspFailed &&
            settings.soundAudition == null)
          _ClippingAdvice(
            peak: peak!,
            target: target,
            apply: () {
              _clippedPeak = null;
              _settling = 3;
              notifyListeners();
              settings.set('pcmVolume', target);
            },
          ),
      ],
    );
  }
}

class _ClippingAdvice extends StatelessWidget {
  const _ClippingAdvice({
    required this.peak,
    required this.target,
    required this.apply,
  });

  final double peak, target;
  final VoidCallback apply;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            l.signalClipPeak(peak.toStringAsFixed(1)),
            style: TextStyle(color: EchoColors.danger, fontSize: 13),
          ),
          TextButton(
            onPressed: apply,
            child: Text(
              l.signalClipApply(target.toStringAsFixed(1)),
              style: TextStyle(color: c.fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpectrumNote extends StatelessWidget {
  const _SpectrumNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 12, color: EchoColors.of(context).fg2),
  );
}

class _SpectrumChart extends StatelessWidget {
  const _SpectrumChart({required this.frame, required this.preview});

  final DspSpectrumFrame frame;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final after = c.tintInk(CoverTint.of(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            _legend(l10n.signalSpectrumBeforeEq, c.fg2),
            _legend(l10n.signalSpectrumAfterEq, after),
            if (preview) _SpectrumNote(l10n.signalSpectrumPreview),
          ],
        ),
        const SizedBox(height: 6),
        RepaintBoundary(
          child: CustomPaint(
            size: const Size(double.infinity, 132),
            painter: _SpectrumPainter(frame, c, after),
          ),
        ),
        const SizedBox(height: 4),
        _ChannelPeak(
          label: l10n.signalLeftChannel,
          level: frame.outputLeftPeakDbfs,
          color: after,
        ),
        const SizedBox(height: 4),
        _ChannelPeak(
          label: l10n.signalRightChannel,
          level: frame.outputRightPeakDbfs,
          color: after,
        ),
        const SizedBox(height: 6),
        Text(
          l10n.signalSpectrumClips(frame.clippedSamples),
          style: TextStyle(
            color: frame.clippedSamples > 0 ? after : c.fg2,
            fontSize: 12,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _legend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 12, height: 2, color: color),
      const SizedBox(width: 5),
      Text(label, style: TextStyle(color: color, fontSize: 12)),
    ],
  );
}

class _ChannelPeak extends StatelessWidget {
  const _ChannelPeak({
    required this.label,
    required this.level,
    required this.color,
  });
  final String label;
  final double? level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final db = level?.isFinite == true ? level : null;
    final fraction = (((db ?? -60) + 60) / 60).clamp(0.0, 1.0);
    final c = EchoColors.of(context);
    return Row(
      spacing: 8,
      children: [
        Text(label, style: TextStyle(color: c.fg2, fontSize: 12)),
        Expanded(
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 3,
            color: color,
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            '${db?.toStringAsFixed(1) ?? '−∞'} dBFS',
            textAlign: TextAlign.end,
            style: TextStyle(
              color: c.fg2,
              fontSize: 12,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.frame, this.colors, this.after);

  final DspSpectrumFrame frame;
  final EchoColors colors;
  final Color after;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 100) return;
    final chart = Rect.fromLTRB(36, 14, size.width - 10, size.height - 18);
    double y(double db) =>
        chart.top + (18 - db.clamp(-90, 18)) / 108 * chart.height;
    double x(int hz) =>
        chart.left +
        math.log(hz / 30) / math.log(frame.maxHz / 30) * chart.width;
    final grid = Paint()..color = colors.hair;
    for (final db in [0, -30, -60, -90]) {
      final line = y(db.toDouble());
      canvas.drawLine(
        Offset(chart.left, line),
        Offset(chart.right, line),
        grid,
      );
      _label(canvas, '$db', Offset(0, line - 6));
    }
    _label(canvas, 'dBFS', Offset.zero);
    for (final (hz, label) in [
      (100, '100 Hz'),
      (1000, '1 kHz'),
      (10000, '10 kHz'),
    ]) {
      if (hz >= frame.maxHz) break;
      final line = x(hz);
      canvas.drawLine(
        Offset(line, chart.top),
        Offset(line, chart.bottom),
        grid,
      );
      _label(canvas, label, Offset(line - 12, chart.bottom + 4));
    }
    canvas.save();
    canvas.clipRect(chart.inflate(1));
    _line(canvas, chart, frame.after, after, 1.8, y);
    _line(canvas, chart, frame.before, colors.fg2, 1, y, dashed: true);
    canvas.restore();
  }

  void _label(Canvas canvas, String label, Offset at) {
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(fontSize: 10, color: colors.fg2),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, at);
    text.dispose();
  }

  void _line(
    Canvas canvas,
    Rect chart,
    List<double> values,
    Color color,
    double width,
    double Function(double) y, {
    bool dashed = false,
  }) {
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = chart.left + chart.width * (i + .5) / values.length;
      final height = y(values[i]);
      if (i == 0) {
        path.moveTo(x, height);
      } else {
        path.lineTo(x, height);
      }
    }
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round;
    if (!dashed) {
      canvas.drawPath(path, stroke);
      return;
    }
    for (final metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 6) {
        canvas.drawPath(metric.extractPath(start, start + 3), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter old) =>
      frame != old.frame || colors != old.colors || after != old.after;
}

DspSpectrumFrame _previewFrame(int tick, double gain) {
  final before = List.generate(64, (i) {
    return -38 -
        i * .35 +
        8 * math.sin(i * .3) +
        4 * math.sin(i * .66 + tick * .6);
  });
  final after = List.generate(64, (i) {
    final distance = (i - 32) / 7;
    return before[i] + 11 * math.exp(-distance * distance);
  });
  final peak = 2.1 + gain;
  return (
    maxHz: 20000,
    before: before,
    after: after,
    clippedSamples: peak > 0 ? 3 : 0,
    outputPeakDbfs: peak,
    outputLeftPeakDbfs: peak,
    outputRightPeakDbfs: peak - 2,
    outputRmsDbfs: -15.0 + gain,
    inputRmsDbfs: -18.0,
  );
}
