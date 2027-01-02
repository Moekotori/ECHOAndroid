import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'ai_lyrics_art.dart';
import 'lyric_text.dart';
import 'lyrics_style.dart';
import 'lyrics_surface.dart';
import 'word_effect.dart';

/// A local, silent timing example. No player commands or inference jobs.
/// Dragging the waveform paints exactly the same glyphs as the lyrics page.
class AiLyricsPreview extends StatefulWidget {
  const AiLyricsPreview({super.key});

  @override
  State<AiLyricsPreview> createState() => _PreviewState();
}

class _PreviewState extends State<AiLyricsPreview>
    with SingleTickerProviderStateMixin {
  late final _clock =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 4100),
          value: .47,
        )
        ..addListener(_sweep)
        ..addStatusListener((_) => _updateControl());

  bool _initialFrame = true;
  final _control = ValueNotifier(Icons.play_arrow_rounded);
  final _sung = ValueNotifier(0.0);
  final _percent = ValueNotifier(47);
  List<int> _bounds = const [0];
  String _text = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final text = context.l10n.wordHighlightSample;
    if (text != _text) {
      _text = text;
      var end = 0;
      _bounds = [
        0,
        for (final cluster in text.characters) (end += cluster.length),
      ];
      _sweep();
    }
    if (Motion.reduced(context) || !TickerMode.valuesOf(context).enabled) {
      _clock.stop();
      _updateControl();
    }
  }

  void _sweep() {
    final count = _bounds.length - 1;
    if (count == 0) return;
    // The last syllable is held longer than the preceding ones.
    final pos = _clock.value * (count + 1.35);
    final i = math.min(pos.floor(), count - 1);
    final progress = (pos - i) / (i == count - 1 ? 2.35 : 1);
    _sung.value =
        _bounds[i] + (_bounds[i + 1] - _bounds[i]) * progress.clamp(0, 1);
  }

  void _updateControl() {
    _percent.value = (_clock.value * 100).round();
    _control.value = _clock.isAnimating
        ? Icons.pause_rounded
        : _clock.isCompleted
        ? Icons.replay_rounded
        : Icons.play_arrow_rounded;
  }

  void _seek(double value) {
    _initialFrame = false;
    _clock.value = value.clamp(0, 1);
    _updateControl();
  }

  void _toggle() {
    if (_clock.isAnimating) {
      _clock.stop();
    } else if (Motion.reduced(context)) {
      _seek(_clock.isCompleted ? 0 : _clock.value + .2);
    } else {
      _clock.forward(
        from: _initialFrame || _clock.isCompleted ? 0 : _clock.value,
      );
    }
    _initialFrame = false;
    _updateControl();
  }

  @override
  void dispose() {
    _clock.dispose();
    _sung.dispose();
    _control.dispose();
    _percent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = EchoColors.of(context);
    final effect = WordEffect.parse(
      SettingsScope.of(context).text(WordEffect.key),
    );
    const surface = LyricsSurface(
      ink: Colors.white,
      dim: Colors.white,
      accent: Color(0xffffd9af),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: LyricStationArt(daylight: !colors.isDark),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 18, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.graphic_eq_rounded,
                    color: Color(0xffded9fd),
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      l.aiWordExample,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: Color(0xffe3defa),
                        fontWeight: FontWeight.w600,
                        letterSpacing: .4,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 13),
              FractionallySizedBox(
                widthFactor: .67,
                alignment: Alignment.centerLeft,
                child: DefaultTextStyle(
                  style: DefaultTextStyle.of(context).style.copyWith(
                    fontSize: 29,
                    height: 1.4,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -.4,
                  ),
                  child: LyricText(
                    LyricLineState(
                      text: _text,
                      index: 0,
                      offset: 0,
                      fontSize: 29,
                      surface: surface,
                      sweep: _sung,
                      effect: effect,
                      holds: {
                        if (_bounds.length > 1) _bounds[_bounds.length - 2],
                      },
                    ),
                    restOpacity: .54,
                  ),
                ),
              ),
              const SizedBox(height: 26),
              Row(
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: ListenableBuilder(
                      listenable: _control,
                      builder: (context, _) => IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: _clock.isAnimating
                            ? l.aiWordPause
                            : l.aiWordPlay,
                        onPressed: _toggle,
                        icon: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: Color(0xfff7f5ff),
                            shape: BoxShape.circle,
                          ),
                          child: SizedBox.square(
                            dimension: 36,
                            child: Icon(
                              _control.value,
                              size: 24,
                              color: const Color(0xff2b254d),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        void seek(Offset p) => _seek(
                          (p.dx - 3) /
                              (box.maxWidth - 6).clamp(1, double.infinity),
                        );
                        return ValueListenableBuilder(
                          valueListenable: _percent,
                          builder: (context, percent, child) => Semantics(
                            label: l.aiWordExample,
                            slider: true,
                            value: '$percent%',
                            increasedValue: '${math.min(100, percent + 10)}%',
                            decreasedValue: '${math.max(0, percent - 10)}%',
                            onIncrease: () => _seek(_clock.value + .1),
                            onDecrease: () => _seek(_clock.value - .1),
                            child: child,
                          ),
                          child: GestureDetector(
                            key: const ValueKey('ai-lyrics-waveform'),
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (e) => seek(e.localPosition),
                            onHorizontalDragStart: (e) => seek(e.localPosition),
                            onHorizontalDragUpdate: (e) =>
                                seek(e.localPosition),
                            child: RepaintBoundary(
                              child: CustomPaint(
                                size: Size(box.maxWidth, 48),
                                painter: _Wave(_clock),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Wave extends CustomPainter {
  _Wave(this.position) : super(repaint: position);
  final Animation<double> position;
  @override
  void paint(Canvas canvas, Size size) {
    final length = size.width - 6;
    if (length <= 0) return;
    final count = math.max(2, (length / 4.1).floor());
    final center = size.height / 2;
    final current = 3 + length * position.value;
    final paint = Paint()
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < count; i++) {
      final u = i / (count - 1);
      final x = 3 + u * length;
      final pulse = math.sin(19 * u + .2).abs();
      final grain = math.sin(i * 23.3 + .5).abs();
      final h =
          1.3 + pulse * (3.5 + 8 * grain) * (.45 + .55 * math.sin(math.pi * u));
      paint.color = x <= current
          ? const Color(0xfff2efff)
          : const Color(0x63f0e6ff);
      canvas.drawLine(Offset(x, center - h), Offset(x, center + h), paint);
    }
    paint.color = const Color(0xffffd7ae);
    canvas.drawLine(
      Offset(current, center - 15),
      Offset(current, center + 15),
      paint,
    );
    canvas.drawCircle(Offset(current, center - 15), 2.4, paint);
  }

  @override
  bool shouldRepaint(_Wave oldDelegate) => oldDelegate.position != position;
}
