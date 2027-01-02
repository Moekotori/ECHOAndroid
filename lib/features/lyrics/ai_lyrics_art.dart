import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The station in ECHO's word timing sample. Kept in its own repaint boundary
/// so that scrubbing the line never redraws the sky or the train.
class LyricStationArt extends CustomPainter {
  const LyricStationArt({required this.daylight});

  final bool daylight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    final brush = Paint();
    final sky = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: daylight
          ? const [
              Color(0xff637fbd),
              Color(0xffbeaede),
              Color(0xffffd19c),
              Color(0xff746290),
              Color(0xff232343),
            ]
          : const [
              Color(0xff26234e),
              Color(0xff6863a4),
              Color(0xffffae91),
              Color(0xff705487),
              Color(0xff1d1d3c),
            ],
      stops: const [0, .28, .53, .67, 1],
    );
    canvas.drawRect(bounds, brush..shader = sky.createShader(bounds));
    brush.shader = null;

    // Keep the moon and train round, with the horizon anchored to the right.
    canvas.save();
    final scale = math.min(size.height / 178, size.width / 323);
    canvas.translate(
      size.width - 360 * scale,
      (size.height - 178 * scale) * .45,
    );
    canvas.scale(scale);
    final left = math.min(-5.0, 355 - size.width / scale);

    void fill(Path shape, int color) {
      canvas.drawPath(
        shape,
        brush
          ..color = Color(color)
          ..style = PaintingStyle.fill,
      );
    }

    void box(
      double x,
      double y,
      double w,
      double h,
      int color, [
      double r = 0,
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
        brush
          ..color = Color(color)
          ..style = PaintingStyle.fill,
      );
    }

    void stroke(Path path, double width, int color) {
      canvas.drawPath(
        path,
        brush
          ..color = Color(color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
    }

    void light(double x, double y, double radius, int color) {
      final rc = Rect.fromCircle(center: Offset(x, y), radius: radius);
      canvas.drawRect(
        rc,
        Paint()
          ..shader = RadialGradient(
            colors: [Color(color), Color(color).withValues(alpha: 0)],
          ).createShader(rc),
      );
    }

    light(273, 56, 94, 0x57ffb98e);
    final rng = math.Random(72);
    for (var i = 0; i < 67; i++) {
      final x = rng.nextDouble() * 360;
      final y = rng.nextDouble() * 62;
      canvas.drawCircle(
        Offset(x, y),
        .23 + rng.nextDouble() * .49,
        Paint()..color = const Color(0x9ffcf7ff),
      );
    }
    light(267, 51, 37, 0x8dffcc92);
    canvas.drawCircle(
      const Offset(267, 51),
      12,
      Paint()..color = const Color(0xffffefc7),
    );
    for (final (x, y, length) in const [
      (194.0, 24.0, 38.0),
      (222.0, 39.0, 19.0),
      (324.0, 36.0, 43.0),
      (143.0, 51.0, 60.0),
    ]) {
      fill(
        Path()
          ..moveTo(x, y)
          ..lineTo(x + length, y - length * .28)
          ..lineTo(x + 1, y + 1)
          ..close(),
        0x70fff4db,
      );
      light(x, y, 3.2, 0x99ffedc2);
    }
    for (final (x, y, w) in const [
      (218.0, 57.0, 36.0),
      (249.0, 60.0, 47.0),
      (283.0, 54.0, 60.0),
      (149.0, 71.0, 75.0),
      (199.0, 50.0, 34.0),
    ]) {
      fill(
        Path()
          ..moveTo(x, y)
          ..relativeLineTo(w * .3, -1.3)
          ..relativeLineTo(w * .28, .5)
          ..lineTo(x + w, y - .84)
          ..lineTo(x + w * .75, y + .6)
          ..close(),
        0x52ffdfc1,
      );
    }
    fill(
      Path()
        ..moveTo(left, 85)
        ..lineTo(147, 65)
        ..lineTo(188, 81)
        ..lineTo(209, 72)
        ..lineTo(221, 75)
        ..lineTo(245, 90)
        ..lineTo(275, 76)
        ..lineTo(292, 79)
        ..lineTo(339, 62)
        ..lineTo(364, 67)
        ..lineTo(366, 171)
        ..lineTo(left, 176)
        ..close(),
      0xff967697,
    );
    fill(
      Path()
        ..moveTo(left, 101)
        ..lineTo(152, 80)
        ..lineTo(181, 85)
        ..lineTo(203, 83)
        ..lineTo(249, 102)
        ..lineTo(276, 88)
        ..lineTo(298, 84)
        ..lineTo(321, 73)
        ..lineTo(356, 76)
        ..lineTo(362, 68)
        ..lineTo(365, 184)
        ..lineTo(left, 183)
        ..close(),
      0xff655982,
    );
    for (double x = 140; x < 360; x += 6) {
      final top = 91 + rng.nextDouble() * 13;
      box(x, top, 8, 29, 0xff524975);
      if (rng.nextBool()) box(x + 2, top - 3, 1, 4, 0xff524975);
      for (int j = 0; j < 3; j++) {
        if (rng.nextBool()) box(x + 1 + j * 2, top + 3, 1.4, 1, 0xfff8a47e);
      }
    }
    // The distant platform and its lamps.
    box(left, 114, 370 - left, 90, 0xff302c55);
    for (final (x, y, h) in const [
      (167.0, 87.0, 33.0),
      (209.0, 77.0, 40.0),
      (233.0, 96.0, 22.0),
    ]) {
      box(x, y, 1.4, h, 0xff3c3358);
      box(x - 1, y - 1, 10, 1.5, 0xff403355);
      box(x + 4, y, 4.5, 1.5, 0xffffe7b6);
      light(x + 6, y + 1, 7, 0x88ffb488);
    }
    // Overhead lines converge towards the other end of the platform.
    const iron = 0xff332d53;
    for (final (x, y) in const [(312.0, 24.0), (345.0, 53.0)]) {
      final m = (100 - y) / 78;
      box(x, y, 2.4 * m, 91, iron);
      box(x - 33 * m, y + 5, 39 * m, 1.6 * m, iron);
      for (final dx in [5.0, 26.0]) {
        box(x - dx * m, y + 4, 1.2, 10 * m, iron);
      }
      stroke(
        Path()
          ..moveTo(x - 19 * m, y + 6)
          ..lineTo(x, y + 19 * m),
        1.1 * m,
        iron,
      );
    }
    stroke(
      Path()
        ..moveTo(180, -7)
        ..quadraticBezierTo(247, 27, 287, 36)
        ..quadraticBezierTo(314, 46, 330, 61)
        ..lineTo(366, 77),
      .8,
      0xda393051,
    );
    stroke(
      Path()
        ..moveTo(213, -7)
        ..quadraticBezierTo(257, 16, 307, 37)
        ..quadraticBezierTo(331, 51, 342, 61)
        ..lineTo(366, 71),
      .65,
      0xcc393051,
    );
    stroke(
      Path()
        ..moveTo(309, 34)
        ..quadraticBezierTo(340, 50, 365, 41),
      .7,
      iron,
    );
    // Lit carriages. The windows shrink towards the right-hand vanishing point.
    fill(
      Path()
        ..moveTo(274, 73)
        ..lineTo(364, 92)
        ..lineTo(364, 112)
        ..lineTo(274, 121)
        ..close(),
      0xff342d54,
    );
    stroke(
      Path()
        ..moveTo(279, 74)
        ..lineTo(365, 92),
      1.6,
      0xffedb191,
    );
    stroke(
      Path()
        ..moveTo(280, 106)
        ..lineTo(365, 105),
      2,
      0xffb36d7d,
    );
    final lights = Path();
    for (double x = 285; x < 362;) {
      final perspective = 1 - (x - 284) / 125;
      final top = 84 + (x - 284) * .146;
      final width = 6 * perspective;
      lights
        ..moveTo(x, top)
        ..lineTo(x + width, top + .14 * width)
        ..lineTo(x + width, top + 13 * perspective + .15)
        ..lineTo(x, top + 13 * perspective)
        ..close();
      x += width * 1.56;
    }
    fill(lights, 0xffffd2a0);
    for (final x in [304.0, 333.0, 353.0]) {
      final top = 78 + (x - 284) * .2;
      box(x, top, 2.6, 115 - top, 0xff292643);
    }
    box(241, 72, 42, 48, 0xff675579, 6);
    box(241, 72, 42, 5, 0xfff6c09c, 3);
    box(240, 74, 43, 44, 0xff272443, 4);
    box(244, 81, 35, 18, 0xff855b75, 2);
    box(244, 82, 35, 4, 0xffdc997c, 1);
    box(257, 76, 9, 3, 0xffffd49b, 1);
    box(258, 80, 8, 30, 0xff302c4c, 1);
    box(241, 104, 41, 2.5, 0xffcd7f82);
    for (final x in [246.0, 276.0]) {
      light(x, 110, 12, 0x94ffac72);
      box(x - 2.4, 109, 5, 2.6, 0xffffedc4, 1);
    }
    fill(
      Path()
        ..moveTo(left, 127)
        ..lineTo(360, 112)
        ..lineTo(365, 240)
        ..lineTo(left, 240)
        ..close(),
      0xff262345,
    );
    for (int i = 0; i < 3; i++) {
      stroke(
        Path()
          ..moveTo(126 + i * 55, 164)
          ..lineTo(360, 114 + i * 3),
        1,
        0x47dea8ab,
      );
    }
    canvas.restore();
    // Leave the words and controls on quiet values, even at large text scales.
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xff242442),
            Color(0xf0343055),
            Color(0x96352d53),
            Color(0x00232348),
          ],
          stops: [0, .28, .49, .72],
        ).createShader(bounds),
    );
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x00151431),
            Color(0x00151431),
            Color(0xb517172f),
            Color(0xeb161729),
          ],
          stops: [0, .48, .77, 1],
        ).createShader(bounds),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(LyricStationArt oldDelegate) =>
      oldDelegate.daylight != daylight;
}
