import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// 背景图的处理参数。模糊 0–1 对应 0–30 逻辑像素的高斯模糊；亮度、饱和度 1 为原样。
typedef BackgroundTone = ({double blur, double brightness, double saturation});

const _maxBlurSigma = 30.0;
const _maxEdge = 1440.0;

/// 以 [aspect]（宽 / 高）居中裁满整张图的取景，坐标按原图宽高归一化。
Rect coverCrop(Size image, double aspect) {
  final imageAspect = image.width / image.height;
  if (imageAspect > aspect) {
    final w = aspect / imageAspect;
    return Rect.fromLTWH((1 - w) / 2, 0, w, 1);
  }
  final h = imageAspect / aspect;
  return Rect.fromLTWH(0, (1 - h) / 2, 1, h);
}

/// 把存档里的取景收进 0–1；宽高无效时退回整图居中。
Rect normalizeCrop(Rect crop, Size image, double aspect) {
  if (!(crop.width > 0 && crop.height > 0) ||
      !crop.isFinite ||
      crop.width > 1.0001 ||
      crop.height > 1.0001) {
    return coverCrop(image, aspect);
  }
  final w = crop.width.clamp(0.0, 1.0);
  final h = crop.height.clamp(0.0, 1.0);
  return Rect.fromLTWH(
    crop.left.clamp(0.0, 1 - w),
    crop.top.clamp(0.0, 1 - h),
    w,
    h,
  );
}

/// 亮度 × 饱和度的颜色矩阵（Rec.709 亮度权重）。
List<double> toneMatrix(double brightness, double saturation) {
  const lr = .2126, lg = .7152, lb = .0722;
  final s = saturation, b = brightness, k = 1 - s;
  return [
    b * (lr * k + s), b * lg * k, b * lb * k, 0, 0, //
    b * lr * k, b * (lg * k + s), b * lb * k, 0, 0, //
    b * lr * k, b * lg * k, b * (lb * k + s), 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

/// 把取景范围画成一张整屏位图，模糊和调色一次做完，页面只需贴图。
///
/// [screen] 是逻辑像素的屏幕尺寸，[pixelRatio] 为设备像素比。输出长边不超过 1440；
/// 模糊较重时再减半，放大后看不出差别，省一半内存和绘制时间。
Future<ui.Image> renderBackground(
  ui.Image source,
  Rect crop,
  BackgroundTone tone, {
  required Size screen,
  required double pixelRatio,
}) async {
  final src = Rect.fromLTWH(
    crop.left * source.width,
    crop.top * source.height,
    crop.width * source.width,
    crop.height * source.height,
  );
  final aspect = src.width / src.height;
  var width = math.min(screen.width * pixelRatio, src.width);
  if (width * math.max(1, 1 / aspect) > _maxEdge) {
    width = aspect >= 1 ? _maxEdge : _maxEdge * aspect;
  }
  if (tone.blur > .15) width *= .5;
  width = math.max(width, 64);
  final height = math.max(width / aspect, 64.0);
  final pxPerLogical = width / math.max(screen.width, 1);
  final sigma = tone.blur.clamp(0.0, 1.0) * _maxBlurSigma * pxPerLogical;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()..filterQuality = FilterQuality.medium;
  if (tone.brightness != 1 || tone.saturation != 1) {
    paint.colorFilter = ColorFilter.matrix(
      toneMatrix(tone.brightness, tone.saturation),
    );
  }
  if (sigma > .3) {
    paint.imageFilter = ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.clamp,
    );
  }
  canvas.drawImageRect(source, src, Rect.fromLTWH(0, 0, width, height), paint);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width.round(), height.round());
  } finally {
    picture.dispose();
  }
}

/// 位图的平均亮度（sRGB 编码值按 Rec.709 加权，0–1）：缩成 16×16 再取平均。
Future<double> meanLuma(ui.Image image) async {
  const n = 16;
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    const Rect.fromLTWH(0, 0, n * 1.0, n * 1.0),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final small = await picture.toImage(n, n);
  picture.dispose();
  try {
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return .5;
    var sum = 0.0;
    for (var i = 0; i < n * n * 4; i += 4) {
      sum +=
          .2126 * data.getUint8(i) +
          .7152 * data.getUint8(i + 1) +
          .0722 * data.getUint8(i + 2);
    }
    return sum / (n * n * 255);
  } finally {
    small.dispose();
  }
}

/// 从处理后的背景里取两种点缀色：上三分之一和下三分之一的平均色，
/// 略提饱和度、把亮度收在中段，给卡片做淡渐变用（太暗太亮都看不出颜色）。
Future<List<Color>> accentColors(ui.Image image) async {
  const cols = 4, rows = 9;
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    const Rect.fromLTWH(0, 0, cols * 1.0, rows * 1.0),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final small = await picture.toImage(cols, rows);
  picture.dispose();
  try {
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return const [];
    Color band(int from, int to) {
      var r = 0, g = 0, b = 0, n = 0;
      for (var y = from; y < to; y++) {
        for (var x = 0; x < cols; x++) {
          final i = (y * cols + x) * 4;
          r += data.getUint8(i);
          g += data.getUint8(i + 1);
          b += data.getUint8(i + 2);
          n++;
        }
      }
      final hsl = HSLColor.fromColor(
        Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n),
      );
      return hsl
          .withSaturation(math.min(1, hsl.saturation * 1.35 + .08))
          .withLightness(hsl.lightness.clamp(.38, .62))
          .toColor();
    }

    return [band(0, 3), band(6, 9)];
  } finally {
    small.dispose();
  }
}
