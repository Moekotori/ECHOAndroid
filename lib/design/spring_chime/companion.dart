import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../motion.dart';
import 'art.dart';

enum SpringResponse { sing, letters, wave }

/// 只响应用户触摸。贴图不跟着每帧重建，特效单独重绘，不改变播放状态。
class SpringCompanion extends StatefulWidget {
  const SpringCompanion({
    super.key,
    required this.child,
    this.response = SpringResponse.sing,
  });
  final Widget child;
  final SpringResponse response;

  @override
  State<SpringCompanion> createState() => _SpringCompanionState();
}

class _SpringCompanionState extends State<SpringCompanion>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(vsync: this);
  Timer? _reply;
  bool get _wave => widget.response == SpringResponse.wave;
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still =
        Motion.reduced(context) ||
        MotionPreference.calmOf(context) ||
        MediaQuery.highContrastOf(context);
    if (_still != still || !TickerMode.valuesOf(context).enabled) {
      _animation.reset();
      _reply?.cancel();
      _reply = null;
    }
    _still = still;
  }

  void _touch() {
    if (_wave || _still) {
      _reply?.cancel();
      setState(() {
        _reply = Timer(const Duration(milliseconds: 1300), () {
          setState(() => _reply = null);
        });
      });
    }
    if (!_still) {
      _animation
        ..duration = Duration(milliseconds: _wave ? 1420 : 1880)
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _reply?.cancel();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peek = _wave && _reply != null;
    return Semantics(
      label: context.l10n.themePresetSpringChime,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _touch,
        child: RepaintBoundary(
          child: Stack(
            fit: StackFit.passthrough,
            clipBehavior: Clip.none,
            children: [
              Opacity(opacity: peek ? 0 : 1, child: widget.child),
              if (peek)
                const Positioned.fill(
                  child: SpringArt('peek', decodeWidth: 192),
                ),
              if (_still && _reply != null && !_wave)
                const Positioned.fill(
                  child: Align(
                    alignment: Alignment(.76, -.66),
                    child: Icon(
                      Icons.favorite_rounded,
                      size: 20,
                      color: Color(0xffff6687),
                    ),
                  ),
                )
              else if (!_still)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _CompanionPainter(_animation, widget.response),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 沿用 PC companion.rs 与 celebration.rs 的落点、间隔和色值。
class _CompanionPainter extends CustomPainter {
  _CompanionPainter(this.animation, this.response) : super(repaint: animation);
  final AnimationController animation;
  final SpringResponse response;

  @override
  void paint(Canvas canvas, Size size) {
    if (!animation.isAnimating) return;
    final age = animation.value * animation.duration!.inMilliseconds / 1000;
    if (response == SpringResponse.letters) {
      _letters(canvas, size, age);
      return;
    }
    final small = response == SpringResponse.wave;
    if (!small) {
      final radius = (size.width * .143).clamp(24.0, 92.0);
      for (final (x, y, delay) in const [(.35, .29, 0.0), (.85, .15, .35)]) {
        _firework(
          canvas,
          Offset(x * size.width, y * size.height),
          radius,
          (age - delay) / 1.12,
        );
      }
    }
    final r = small ? 5.0 : (size.width * .031).clamp(5.0, 16.0);
    for (var i = 0; i < (small ? 5 : 9); i++) {
      final t = (age - .115 * i) / .95;
      if (t <= 0 || t >= 1) continue;
      final side = i.isEven ? -1.0 : 1.0;
      final x = small
          ? .5 + side * (.31 + t * .15)
          : .63 + side * (.19 + .11 * t);
      final y = small ? .62 - t * .88 : .5 - t * .39;
      final p = Offset(
        size.width * x + r * math.sin(5 * t) * side,
        size.height * y,
      );
      final a = _fade(t);
      _stamp(
        canvas,
        p,
        r * (.6 + a * .5),
        side * (t - .3),
        _colors[i % 3].withValues(alpha: a),
        heart: i % 3 == 0,
      );
    }
  }

  void _letters(Canvas canvas, Size size, double age) {
    const letters = [
      (.28, -.4, Color(0xffff8da3)),
      (.88, .29, Color(0xffffc270)),
      (.37, .32, Color(0xfffc517a)),
    ];
    for (final (i, (target, turn, tint)) in letters.indexed) {
      final t = (age - .29 * i) / 1.27;
      if (t <= 0 || t >= 1) continue;
      final alpha = _fade(t);
      final r = (size.width * .045).clamp(7.0, 24.0) * (.6 + alpha * .4);
      final x = target > .5 ? .72 : .48;
      canvas.save();
      canvas.translate(
        size.width * (target + (x - target) * (1 - t) * (1 - t)),
        size.height * (.62 - .58 * t),
      );
      canvas.rotate(turn + .28 * math.sin(2 * math.pi * t));
      canvas.scale(r);
      final paint = Paint();
      for (final (s, color) in [
        (1.14, const Color(0xff8f3058)),
        (1.04, const Color(0xfffff1dc)),
        (.91, tint),
      ]) {
        canvas.drawRect(
          Rect.fromLTRB(-s, -.72 * s, s, .72 * s),
          paint..color = color.withValues(alpha: alpha),
        );
      }
      canvas.drawPath(
        _flap,
        paint..color = const Color(0xfffff2d7).withValues(alpha: alpha),
      );
      _stamp(
        canvas,
        Offset.zero,
        .43,
        0,
        const Color(0xffbd264b).withValues(alpha: alpha),
        heart: true,
      );
      canvas.restore();
    }
  }

  static final _flap = Path()
    ..moveTo(-.96, -.68)
    ..lineTo(.96, -.68)
    ..lineTo(0, .14)
    ..close();

  @override
  bool shouldRepaint(_CompanionPainter old) =>
      old.animation != animation || old.response != response;
}

const _colors = [Color(0xfff74b75), Color(0xffffaa40), Color(0xffff81a2)];
double _fade(double t) => math.min(t * 5, (1 - t) * 4).clamp(0.0, 1.0);

final _heart = Path()
  ..moveTo(0, .88)
  ..cubicTo(-2, -.35, -.66, -1.56, 0, -.58)
  ..cubicTo(.66, -1.56, 2, -.35, 0, .88)
  ..close();
final _note = Path()
  ..addOval(const Rect.fromLTWH(-.85, .16, 1.03, .80))
  ..moveTo(-.14, .55)
  ..lineTo(-.14, -1)
  ..lineTo(.85, -.74)
  ..lineTo(.85, -.22)
  ..lineTo(.18, -.45)
  ..lineTo(.18, .55)
  ..close();

void _stamp(
  Canvas canvas,
  Offset center,
  double radius,
  double angle,
  Color color, {
  required bool heart,
}) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.rotate(angle);
  canvas.scale(radius);
  canvas.drawPath(heart ? _heart : _note, Paint()..color = color);
  canvas.restore();
}

void _firework(Canvas canvas, Offset start, double radius, double progress) {
  if (progress <= 0 || progress >= 1) return;
  final paint = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeWidth = radius < 32 ? 1.15 : 1.8;
  final tip = 1 - math.pow(1 - progress, 3).toDouble();
  final fall = Offset(0, radius * .4 * progress * progress);
  for (var i = 0; i < 24; i++) {
    final ray = Offset.fromDirection(
      i * math.pi / 12,
      radius * (i.isEven ? 1 : .74),
    );
    paint.color = _colors[i % 3].withValues(alpha: 1 - progress);
    canvas.drawLine(
      start + fall + ray * tip * (.45 + .55 * progress),
      start + fall + ray * tip,
      paint,
    );
  }
}

class SpringBurst extends CustomPainter {
  SpringBurst(this.timeline, this.origin, {this.glyph})
    : super(repaint: timeline);
  final Animation<double> timeline;
  final Offset origin;
  final IconData? glyph;

  @override
  void paint(Canvas canvas, Size size) {
    final progress = timeline.value / .55;
    if (progress <= 0 || progress >= 1) return;
    final start = Offset(size.width * origin.dx, size.height * origin.dy);
    final radius = size.shortestSide * .46;
    if (glyph == null) {
      _firework(canvas, start, radius, progress);
      return;
    }
    for (var i = 0; i < 5; i++) {
      final t = progress * 1.38 - i * .09;
      if (t <= 0 || t >= 1) continue;
      final side = i.isEven ? -1.0 : 1.0;
      final center =
          start +
          Offset(
            side * radius * (.26 + i * .096) * math.sin(t * 2),
            -radius * t * (1 + i * .16),
          );
      _stamp(
        canvas,
        center,
        6 + 2.4 * math.sin(t * math.pi),
        side * (t - .5),
        _colors[i % 3].withValues(alpha: _fade(t)),
        heart: glyph == Icons.favorite_rounded,
      );
    }
  }

  @override
  bool shouldRepaint(SpringBurst old) =>
      timeline != old.timeline || origin != old.origin || glyph != old.glyph;
}
