import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import 'cover_palette.dart';

/// 「字排海报」的三色：纸、墨和一种专色，都从封面的主色相派生。
///
/// 本机曲目读真实封面统计主色相；读出来之前和没有封面时用封面种子色相。
/// 读完后 [changes] 加一，播放页据此重建换色。
abstract final class PosterPalette {
  static final changes = ValueNotifier<int>(0);
  static final _hues = <String, double?>{};

  static double hueOf(CoverArt art) {
    final id = art.localTrackId;
    if (id == null) return art.hue;
    if (_hues.containsKey(id)) return _hues[id] ?? art.hue;
    if (_hues.length >= 48) _hues.remove(_hues.keys.first);
    _hues[id] = null;
    CoverPalette.of(art).then((colors) {
      if (colors == null || colors.isEmpty) return;
      _hues[id] = HSLColor.fromColor(colors.first).hue;
      changes.value++;
    });
    return art.hue;
  }

  static ({Color paper, Color ink, Color spot}) colors(double hue) {
    final h = hue % 360;
    // 黄绿到青这一段同样明度看着发白，专色压暗一点才立得住。
    final spotLightness = h > 40 && h < 190 ? .40 : .52;
    return (
      paper: HSLColor.fromAHSL(1, h, .42, .91).toColor(),
      ink: HSLColor.fromAHSL(1, h, .30, .08).toColor(),
      spot: HSLColor.fromAHSL(1, h, .82, spotLightness).toColor(),
    );
  }
}
