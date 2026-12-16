import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// 封面上叠的胶片颗粒。全应用共用一张 128px 灰阶噪声，生成一次。
abstract final class Grain {
  static final image = ValueNotifier<ui.Image?>(null);
  static bool _started = false;

  /// 一个噪点约等于一个物理像素，颗粒细而不糊成雪花。
  static const _scale = 1 / 3;

  static void ensure() {
    if (_started) return;
    _started = true;
    const n = 128;
    final px = Uint8List(n * n * 4);
    final r = math.Random(7);
    for (var i = 0; i < n * n; i++) {
      final v = r.nextInt(256);
      px[i * 4] = v;
      px[i * 4 + 1] = v;
      px[i * 4 + 2] = v;
      px[i * 4 + 3] = 255;
    }
    ui.decodeImageFromPixels(
      px,
      n,
      n,
      ui.PixelFormat.rgba8888,
      (img) => image.value = img,
    );
  }

  static void paint(Canvas canvas, Rect rect, {double opacity = .2}) {
    final img = image.value;
    if (img == null) return;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ImageShader(
          img,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.diagonal3Values(_scale, _scale, 1).storage,
        )
        ..blendMode = BlendMode.overlay
        ..color = Color.fromRGBO(255, 255, 255, opacity),
    );
  }
}
