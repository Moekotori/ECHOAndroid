import 'dart:ui' as ui;

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

Future<void> shareEchoCard(
  BuildContext context, {
  required String heading,
  required String body,
  String? footer,
  double hue = 230,
}) async {
  const width = 640.0;
  const padding = 52.0;
  final direction = Directionality.of(context);
  TextPainter text(
    String value,
    double size,
    FontWeight weight,
    Color color,
    int lines,
  ) => TextPainter(
    text: TextSpan(
      text: value,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontWeight: weight,
        height: 1.24,
      ),
    ),
    textDirection: direction,
    maxLines: lines,
    ellipsis: '…',
  )..layout(maxWidth: width - padding * 2);

  final title = text(heading, 23, FontWeight.w600, const Color(0xffefedff), 2);
  final message = text(body, 38, FontWeight.w700, Colors.white, 8);
  final credit = footer == null
      ? null
      : text(footer, 23, FontWeight.w400, const Color(0xffefedff), 2);
  final height =
      (padding * 2 +
              title.height +
              message.height +
              (credit == null ? 0 : 28 + credit.height) +
              42)
          .ceil();
  final bounds = Rect.fromLTWH(0, 0, width, height.toDouble());
  final tint = HSLColor.fromAHSL(1, hue % 360, .36, .3).toColor();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    bounds,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [tint, const Color(0xff12121a)],
      ).createShader(bounds),
  );
  title.paint(canvas, const Offset(padding, padding));
  final top = padding + title.height + 42;
  message.paint(canvas, Offset(padding, top));
  credit?.paint(canvas, Offset(padding, top + message.height + 28));
  title.dispose();
  message.dispose();
  credit?.dispose();
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width.toInt(), height);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('Could not render the image');
      await const LocalLibraryFiles().shareImage(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
