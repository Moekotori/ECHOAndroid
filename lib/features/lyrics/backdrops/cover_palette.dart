import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';

/// 从封面取四种颜色，给流光背景用。
///
/// 本机曲目解码 128 px 封面缩到 24 px 统计色相；没有图（样例、生成封面）时按封面色相派生。
/// 颜色统一压到适合做背景的明度和饱和度，保证白字可读。
abstract final class CoverPalette {
  // 随缩略图字节一起失效，替换本地封面后不会读到旧配色。
  static final _cache = Expando<Future<List<Color>?>>();

  /// 立即可用的颜色：按色相派生，真实封面读出来之前先用它。
  static List<Color> fromHue(double hue) => [
    _tone(HSLColor.fromAHSL(1, hue % 360, .72, .5)),
    _tone(HSLColor.fromAHSL(1, _near(hue, 48), .66, .42)),
    _tone(HSLColor.fromAHSL(1, _near(hue, -30), .74, .28)),
    _tone(HSLColor.fromAHSL(1, _near(hue, 18), .8, .64)),
  ];

  /// 派生色相落在 214–356 之间，越界时反射回来，不偏到青绿或橙红（深色的 200 附近看着发青）。
  static double _near(double hue, double offset) {
    const lo = 214.0, hi = 356.0;
    final base = hue % 360;
    if (base < lo || base > hi) return (base + offset) % 360;
    var v = base + offset;
    if (v > hi) v = hi - (v - hi);
    if (v < lo) v = lo + (lo - v);
    return v.clamp(lo, hi);
  }

  /// 真实封面的颜色；没有封面或读取失败时为 null。
  static Future<List<Color>?> of(CoverArt art) async {
    if (art.localTrackId == null) return null;
    return fromThumbnail(art);
  }

  /// 也供已展示非本机封面的舞台调用，复用封面控件的小图请求与取色结果。
  static Future<List<Color>?> fromThumbnail(CoverArt art) async {
    final bytes = await CoverImage.thumbnailBytes(art);
    if (bytes == null || bytes.isEmpty) return null;
    return _cache[bytes] ??= _read(bytes);
  }

  static Future<List<Color>?> _read(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 24,
        targetHeight: 24,
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData();
      if (data == null) return null;
      return _extract(data.buffer.asUint8List());
    } on Object {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// 按 12 个色相桶加权（饱和度高的像素权重大），取最重的四桶的平均色。
  static List<Color>? _extract(List<int> rgba) {
    final weight = List.filled(12, 0.0);
    final sums = List.generate(12, (_) => [0.0, 0.0, 0.0]);
    var gray = [0.0, 0.0, 0.0];
    var grayN = 0;
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final c = Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
      final hsl = HSLColor.fromColor(c);
      if (hsl.saturation < .14 || hsl.lightness < .08 || hsl.lightness > .94) {
        gray = [gray[0] + c.r, gray[1] + c.g, gray[2] + c.b];
        grayN++;
        continue;
      }
      final b = (hsl.hue / 30).floor() % 12;
      final w = .4 + hsl.saturation;
      weight[b] += w;
      sums[b][0] += c.r * w;
      sums[b][1] += c.g * w;
      sums[b][2] += c.b * w;
    }
    final order = List.generate(12, (i) => i)
      ..sort((a, b) => weight[b].compareTo(weight[a]));
    final picked = <Color>[
      for (final b in order.take(4))
        if (weight[b] > 0)
          _tone(
            HSLColor.fromColor(
              Color.from(
                alpha: 1,
                red: sums[b][0] / weight[b],
                green: sums[b][1] / weight[b],
                blue: sums[b][2] / weight[b],
              ),
            ),
          ),
    ];
    if (picked.isEmpty) {
      if (grayN == 0) return null;
      // 黑白封面：用它自己的灰调，做成冷暖两档。
      final g = Color.from(
        alpha: 1,
        red: gray[0] / grayN,
        green: gray[1] / grayN,
        blue: gray[2] / grayN,
      );
      final l = HSLColor.fromColor(g).lightness.clamp(.25, .55);
      return [
        HSLColor.fromAHSL(1, 230, .12, l).toColor(),
        HSLColor.fromAHSL(1, 250, .1, l * .8).toColor(),
        HSLColor.fromAHSL(1, 210, .08, l * .6).toColor(),
        HSLColor.fromAHSL(1, 240, .1, math.min(.6, l * 1.2)).toColor(),
      ];
    }
    // 颜色不够四种时，用已有颜色偏移色相补齐，避免背景单调。
    var k = 0;
    while (picked.length < 4) {
      final h = HSLColor.fromColor(picked[k % picked.length]);
      picked.add(
        _tone(
          h
              .withHue((h.hue + 28.0 * (k.isEven ? 1 : -1)) % 360)
              .withLightness(h.lightness * (k.isEven ? .8 : 1.15)),
        ),
      );
      k++;
    }
    return picked;
  }

  /// 按亮度排成深底、中调、亮调、光四层，再把明度往各层的目标拉开：
  /// 封面四种颜色深浅相近时背景也有前后层次，不会糊成一片同样亮的色块。
  static List<Color> layered(List<Color> colors) {
    if (colors.isEmpty) return colors;
    final sorted = [
      for (var i = 0; i < 4; i++) HSLColor.fromColor(colors[i % colors.length]),
    ]..sort((a, b) => a.lightness.compareTo(b.lightness));
    const lightness = [.13, .27, .42, .6];
    const saturation = [.62, .58, .54, .5];
    return [
      for (var i = 0; i < 4; i++)
        sorted[i]
            .withLightness(sorted[i].lightness * .3 + lightness[i] * .7)
            .withSaturation(
              (sorted[i].saturation * .5 + saturation[i] * .5).clamp(.14, .72),
            )
            .toColor(),
    ];
  }

  /// 压到背景用的范围：不太亮（白字可读）、不太灰（有流光感）。
  static Color _tone(HSLColor c) => c
      .withSaturation(c.saturation.clamp(.42, .85))
      .withLightness(c.lightness.clamp(.22, .64))
      .toColor();
}
