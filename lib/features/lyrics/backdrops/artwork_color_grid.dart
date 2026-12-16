import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../../design/cover_art.dart';

/// Small shared decode of the current cover. The raw artwork is also used by
/// Full cover.
class ArtworkColorGrid {
  const ArtworkColorGrid._(this.side, this.colors);

  static final _decoded = Expando<Map<int, Future<ArtworkColorGrid?>>>();
  final int side;
  final List<ui.Color> colors;

  static Future<ArtworkColorGrid?> load(CoverArt cover, {int size = 32}) async {
    final bytes = await CoverImage.thumbnailBytes(cover);
    if (bytes == null || bytes.isEmpty) return null;
    final sizes = _decoded[bytes] ??= {};
    return sizes.putIfAbsent(size, () => _decode(bytes, size));
  }

  static Future<ArtworkColorGrid?> _decode(Uint8List bytes, int side) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: side,
        targetHeight: side,
      );
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final pixels = await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          if (pixels == null || image.width != side || image.height != side) {
            return null;
          }
          return ArtworkColorGrid._(side, [
            for (var i = 0; i < pixels.lengthInBytes; i += 4)
              ui.Color.fromARGB(
                255,
                pixels.getUint8(i),
                pixels.getUint8(i + 1),
                pixels.getUint8(i + 2),
              ),
          ]);
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } on Exception {
      return null;
    }
  }

  factory ArtworkColorGrid.fallback(double hue) {
    const side = 32;
    ui.Color pixel(int x, int y) {
      final u = x / (side - 1), v = y / (side - 1);
      final wave =
          .5 +
          .21 * math.sin(u * 6 + v * 8) +
          .21 * math.cos(u * 8 - v * 5 + hue / 60);
      return ui.Color.from(
        alpha: 1,
        red: wave * (.45 + hue / 720),
        green: wave * (.76 - hue / 720),
        blue: wave,
      );
    }

    return ArtworkColorGrid._(side, [
      for (var y = 0; y < side; y++)
        for (var x = 0; x < side; x++) pixel(x, y),
    ]);
  }

  ui.Color sample(double u, double v) {
    final x = (u * side - .5).clamp(0.0, side - 1.0);
    final y = (v * side - .5).clamp(0.0, side - 1.0);
    final x0 = x.floor(), y0 = y.floor();
    final x1 = math.min(x0 + 1, side - 1), y1 = math.min(y0 + 1, side - 1);
    return ui.Color.lerp(
      ui.Color.lerp(colors[y0 * side + x0], colors[y0 * side + x1], x - x0),
      ui.Color.lerp(colors[y1 * side + x0], colors[y1 * side + x1], x - x0),
      y - y0,
    )!;
  }

  ui.Color edge({required bool top}) {
    final band = math.max(1, side ~/ 5) * side;
    final first = top ? 0 : colors.length - band;
    var r = 0.0, g = 0.0, b = 0.0, total = 0.0;
    for (var i = first; i < first + band; i++) {
      final c = colors[i];
      final chroma =
          math.max(c.r, math.max(c.g, c.b)) - math.min(c.r, math.min(c.g, c.b));
      final weight = .06 + chroma * chroma;
      r += c.r * weight;
      g += c.g * weight;
      b += c.b * weight;
      total += weight;
    }
    return ui.Color.from(
      alpha: 1,
      red: r / total,
      green: g / total,
      blue: b / total,
    );
  }
}
