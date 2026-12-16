import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'groove_timeline.dart';

const _coral = Color(0xFFFF7A63);
const _ink = Color(0xFFE9ECF7);
const _dim = Color(0xFFB4BBD0);

void _toUnit(Canvas canvas, Size size) {
  final scale = size.shortestSide / GrooveSpiral.unit;
  canvas
    ..translate(
      (size.width - GrooveSpiral.unit * scale) / 2,
      (size.height - GrooveSpiral.unit * scale) / 2,
    )
    ..scale(scale);
}

/// The vinyl itself: shadow, body, fine grooves, dead wax and rim. It never
/// changes, so it rasterizes once.
class GrooveDiscPainter extends CustomPainter {
  const GrooveDiscPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    _toUnit(canvas, size);
    const c = GrooveSpiral.center;
    canvas.drawCircle(
      c.translate(0, 3.2),
      98,
      Paint()
        ..color = const Color(0x8C000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawCircle(
      c,
      99,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF12141B), Color(0xFF0A0B10), Color(0xFF060709)],
          stops: [.32, .74, 1],
        ).createShader(Rect.fromCircle(center: c, radius: 99)),
    );

    // Fine grooves with an uneven sheen, like pressed vinyl.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .22;
    var i = 0;
    for (var r = 38.0; r < 96.2; r += .72, i++) {
      groove.color = _ink.withValues(alpha: (6 + (i * 37) % 11) / 255);
      canvas.drawCircle(c, r, groove);
    }
    groove
      ..strokeWidth = .35
      ..color = _ink.withValues(alpha: .14);
    canvas
      ..drawCircle(c, 96.7, groove)
      ..drawCircle(c, 37.4, groove);

    // Dead wax and the run-out groove around the label.
    canvas.drawCircle(c, 37, Paint()..color = const Color(0xFF0C0D12));
    groove
      ..strokeWidth = .3
      ..color = _ink.withValues(alpha: .16);
    canvas.drawCircle(c, 33.8, groove);

    // The lyric groove, brightest near the stylus.
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .34
      ..strokeCap = StrokeCap.round;
    var from = GrooveSpiral.at(GrooveSpiral.minAngle);
    for (
      var a = GrooveSpiral.minAngle + .04;
      a <= GrooveSpiral.maxAngle;
      a += .04
    ) {
      final to = GrooveSpiral.at(a);
      line.color = _ink.withValues(alpha: .05 + GrooveSpiral.ink(a) * .32);
      canvas.drawLine(from, to, line);
      from = to;
    }

    canvas.drawCircle(
      c,
      98.9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x55FFFFFF), Color(0x08FFFFFF), Color(0x2EFFFFFF)],
          stops: [0, .55, 1],
        ).createShader(Rect.fromCircle(center: c, radius: 99)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(GrooveDiscPainter oldDelegate) => false;
}

/// Which line is lit. A newly sung line brightens while the one before it
/// settles back into the groove.
class GrooveFocus {
  GrooveFocus(this.fade);

  final Animation<double> fade;
  int current = -1;
  int previous = -1;

  double get t => Curves.easeOutCubic.transform(fade.value);

  /// 0 for an ordinary line, 1 for a fully lit one.
  double litOf(int index) => index == current
      ? t
      : index == previous
      ? 1 - t
      : 0;
}

/// Lyrics cut into the groove. Repaints whenever the record turns or the lit
/// line changes.
class GrooveTextPainter extends CustomPainter {
  GrooveTextPainter({
    required this.spin,
    required this.glyphs,
    required this.timeline,
    required this.focus,
    required Listenable repaint,
    this.now,
    this.meta,
    this.sung,
    this.wordHighlight = false,
  }) : super(repaint: repaint);

  final ValueListenable<double> spin;
  final GrooveGlyphs glyphs;
  final GrooveTimeline timeline;
  final GrooveFocus focus;

  /// The lyric clock, or null for fixed lines.
  final Duration Function()? now;

  /// Repeated around the record on the cover page, where there are no lyrics.
  final String? meta;
  final double Function()? sung;
  final bool wordHighlight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    _toUnit(canvas, size);
    final at = spin.value;
    final from = at + GrooveSpiral.minAngle * GrooveSpiral.needle;
    final to = at + GrooveSpiral.maxAngle * GrooveSpiral.needle;
    if (meta case final meta?) {
      final width = math.max(1.0, glyphs.measure(meta));
      for (var offset = (from / width).floor() * width; offset < to;) {
        _cut(canvas, meta, offset, at);
        offset += width;
      }
    } else {
      final now = this.now?.call();
      final runs = timeline.runs;
      for (var i = timeline.firstInView(from); i < runs.length; i++) {
        final run = runs[i];
        if (run.offset > to) break;
        final lit = now == null ? (i == 1 ? 1.0 : 0.0) : focus.litOf(i);
        var done = 0.0;
        if (now == null) {
          done = sung?.call() ?? 0;
        } else if (wordHighlight && lit > 0) {
          final line = run.line!;
          done = i != focus.current
              ? line.text.length.toDouble()
              : line.hasWords
              ? line.sungChars(now, lineEnd: run.end)
              : run.fraction(now) * line.text.length;
        }
        _cut(canvas, run.text, run.offset, at, lit: lit, done: done);
      }
    }
    canvas.restore();
  }

  /// Draws [text] from [offset] along the groove. [lit] brightens it towards
  /// the sung colours; [done] counts its sung characters, fractions included,
  /// and the boundary glyph is wiped part coral, part white.
  void _cut(
    Canvas canvas,
    String text,
    double offset,
    double at, {
    double lit = 0,
    double done = 0,
  }) {
    // Quantized so the glyph cache stays small during playback.
    final level = (lit * 8).round() / 8;
    var start = offset;
    var end = 0;
    for (final char in text.characters.take(160)) {
      end += char.length;
      final advance = glyphs.advance(char);
      final angle = (start + advance / 2 - at) / GrooveSpiral.needle;
      start += advance;
      if (angle < GrooveSpiral.minAngle) continue;
      if (angle > GrooveSpiral.maxAngle) break;
      if (char.trim().isEmpty) continue;
      final ink = (GrooveSpiral.ink(angle) * 14).round() / 14;
      final dim = _dim.withValues(alpha: ink);
      if (level <= 0 && ink <= 0) continue;
      final sung = level <= 0
          ? 0.0
          : ((done - end + char.length) / char.length).clamp(0.0, 1.0);
      final r = GrooveSpiral.radius(angle);
      final scale = math.min(1.06, r / GrooveSpiral.needle);
      canvas
        ..save()
        ..translate(
          GrooveSpiral.center.dx + r * math.sin(angle),
          GrooveSpiral.center.dy - r * math.cos(angle),
        )
        ..rotate(angle + GrooveSpiral.lean)
        ..scale(scale);
      final plain = glyphs.glyph(char, Color.lerp(dim, _ink, level)!);
      final origin = Offset(-plain.width / 2, 1.4);
      if (sung <= 0) {
        plain.paint(canvas, origin);
      } else {
        final coral = glyphs.glyph(char, Color.lerp(dim, _coral, level)!);
        if (sung >= 1) {
          coral.paint(canvas, origin);
        } else {
          final split = origin.dx + plain.width * sung;
          final h = plain.height + 6;
          canvas
            ..save()
            ..clipRect(Rect.fromLTRB(origin.dx - 2, -3, split, h));
          coral.paint(canvas, origin);
          canvas
            ..restore()
            ..save()
            ..clipRect(Rect.fromLTRB(split, -3, -origin.dx + 2, h));
          plain.paint(canvas, origin);
          canvas.restore();
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(GrooveTextPainter oldDelegate) => true;
}

/// Light on the vinyl, the label edge, the spindle and the tonearm. The arm
/// lifts off the record while playback is paused, and rises and drops again
/// when a new song's lyrics replace the old ones.
class GrooveArmPainter extends CustomPainter {
  GrooveArmPainter(this.lift, this.swap)
    : super(repaint: Listenable.merge([lift, swap]));

  final Animation<double> lift;

  /// Runs 0 → 1 across a lyrics change; the arm is highest halfway.
  final Animation<double> swap;

  static const _pivot = Offset(181, 17);
  static const _joint = Offset(113, 21.5);
  static final _stylus = GrooveSpiral.at(0);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    _toUnit(canvas, size);
    const c = GrooveSpiral.center;

    // Two wedges of reflected light that stay put while the record turns.
    final rect = Rect.fromCircle(center: c, radius: 99);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(Rect.fromCircle(center: c, radius: 98.4))
        ..addOval(Rect.fromCircle(center: c, radius: 30.6)),
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0x12FFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0x1AFFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0, .06, .125, .2, .55, .625, .7, 1],
        ).createShader(rect),
    );

    final stroke = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawCircle(
        c,
        30.6,
        stroke
          ..strokeWidth = .9
          ..color = const Color(0xB3000000),
      )
      ..drawCircle(
        c,
        30,
        stroke
          ..strokeWidth = .3
          ..color = const Color(0x1FFFFFFF),
      )
      ..drawCircle(c, 2.3, Paint()..color = const Color(0xFF0A0C11))
      ..drawCircle(
        c,
        2.3,
        stroke
          ..strokeWidth = .45
          ..color = const Color(0x99C7CDE0),
      );

    final drop = math.sin(math.pi * swap.value.clamp(0.0, 1.0));
    _arm(canvas, math.max(lift.value, Curves.easeOut.transform(drop)));
    canvas.restore();
  }

  void _arm(Canvas canvas, double t) {
    final dir = _joint - _pivot;
    final axis = dir / dir.distance;
    final normal = Offset(-axis.dy, axis.dx);
    final head = _stylus - _joint;
    final headAngle = math.atan2(head.dy, head.dx);
    final headLength = head.distance;

    void headshell(Paint plate, [Paint? cartridge]) {
      canvas
        ..save()
        ..translate(_joint.dx, _joint.dy)
        ..rotate(headAngle)
        ..drawRRect(
          RRect.fromLTRBR(
            -1.4,
            -2.6,
            headLength - .8,
            2.6,
            const Radius.circular(.9),
          ),
          plate,
        );
      if (cartridge != null) {
        canvas.drawRRect(
          RRect.fromLTRBR(
            headLength - 6.4,
            -1.9,
            headLength - .3,
            1.9,
            const Radius.circular(.6),
          ),
          cartridge,
        );
      }
      canvas.restore();
    }

    // Shadow on the vinyl; it drifts away as the arm rises.
    final drop = const Offset(1.5, 2.6) * (1 + 2.2 * t);
    final shadow = Paint()
      ..color = Color.fromRGBO(0, 0, 0, .5 - .12 * t)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1 + 1.5 * t)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas
      ..save()
      ..translate(drop.dx, drop.dy)
      ..drawLine(_pivot - axis * 11, _joint, shadow);
    headshell(shadow);
    canvas.restore();

    canvas
      ..save()
      ..translate(_pivot.dx, _pivot.dy - 1.4 * t)
      ..scale(1 + .025 * t)
      ..translate(-_pivot.dx, -_pivot.dy);

    // Counterweight behind the pivot.
    canvas
      ..save()
      ..translate(_pivot.dx - axis.dx * 7.6, _pivot.dy - axis.dy * 7.6)
      ..rotate(math.atan2(axis.dy, axis.dx))
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: 8, height: 6.6),
          const Radius.circular(1.3),
        ),
        Paint()..color = const Color(0xFF2A2F3B),
      )
      ..drawLine(
        const Offset(-3.4, -3),
        const Offset(3.4, -3),
        Paint()
          ..strokeWidth = .5
          ..color = const Color(0x40FFFFFF),
      )
      ..restore();

    final tube = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2
      ..color = const Color(0xFF8D94A7);
    canvas.drawLine(_pivot, _joint, tube);
    canvas.drawLine(
      _pivot - normal * .45,
      _joint - normal * .45,
      tube
        ..strokeWidth = .7
        ..color = const Color(0xFFE4E8F1),
    );

    canvas
      ..drawCircle(
        _pivot.translate(1.2, 2.2),
        8.4,
        Paint()
          ..color = const Color(0x66000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
      )
      ..drawCircle(_pivot, 8.2, Paint()..color = const Color(0xFF151922))
      ..drawCircle(
        _pivot,
        8.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .6
          ..color = const Color(0x33FFFFFF),
      )
      ..drawCircle(
        _pivot,
        4.6,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE1E5EE), Color(0xFF8A91A3)],
          ).createShader(Rect.fromCircle(center: _pivot, radius: 4.6)),
      )
      ..drawCircle(_pivot, 1.8, Paint()..color = const Color(0xFF0B0E17));

    headshell(
      Paint()..color = const Color(0xFF262B36),
      Paint()..color = _coral,
    );
    canvas.restore();

    if (t < 1) {
      canvas.drawCircle(
        _stylus,
        1,
        Paint()..color = _coral.withValues(alpha: 1 - t),
      );
    }
  }

  @override
  bool shouldRepaint(GrooveArmPainter oldDelegate) =>
      oldDelegate.lift != lift || oldDelegate.swap != swap;
}
