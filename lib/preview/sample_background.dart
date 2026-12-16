import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

var _picks = 0;

/// 样例模式的「选择图片」：每次生成一张不同色调的横幅风景图（PNG），
/// 横图方便试取景范围。
Future<Uint8List?> pickSampleBackground() async {
  final hue = (200 + 70.0 * _picks++) % 360;
  const size = Size(2400, 1600);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  Color hsl(double h, double s, double l) =>
      HSLColor.fromAHSL(1, h % 360, s, l).toColor();
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [
        hsl(hue, .55, .72),
        hsl(hue + 40, .5, .86),
      ]),
  );
  canvas.drawCircle(
    Offset(size.width * .72, size.height * .32),
    150,
    Paint()..color = hsl(hue + 60, .9, .92),
  );
  for (var layer = 0; layer < 4; layer++) {
    final path = Path()..moveTo(0, size.height);
    final base = size.height * (.5 + layer * .12);
    for (var x = 0.0; x <= size.width; x += 40) {
      path.lineTo(
        x,
        base -
            90 * math.sin(x / (260 + layer * 70) + layer * 1.7) -
            40 * math.sin(x / 90 + layer),
      );
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = hsl(hue - 20 * layer, .35 + layer * .08, .5 - layer * .1),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data?.buffer.asUint8List();
}
