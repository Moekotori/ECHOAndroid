import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';

/// 背景交给歌词样式的颜色。样式想跟随背景时读这里，想自定颜色时可以不读。
@immutable
class LyricsSurface {
  const LyricsSurface({
    required this.ink,
    required this.dim,
    required this.accent,
    this.chrome,
  });

  /// 沿用应用深浅色与封面色。
  factory LyricsSurface.fromColors(EchoColors c, double hue) =>
      LyricsSurface(ink: c.fg, dim: c.fg, accent: c.tintInk(hue));

  /// 当前行的文字色。
  final Color ink;

  /// 其他行的基色，样式按与当前行的距离再降透明度。
  final Color dim;

  /// 强调色，例如逐字高亮或当前行的点缀。
  final Color accent;

  /// 背景要求播放页控件改用的色板，翻到歌词页时随翻页过渡过去。
  /// 为 null 时控件沿用应用的深浅色。
  final EchoColors? chrome;
}
