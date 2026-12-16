import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import 'lyrics_surface.dart';

/// 背景作画时能读到的东西。[line] 与 [playing] 只供跟随，背景不改播放状态。
@immutable
class LyricsBackdropScene {
  const LyricsBackdropScene({
    required this.cover,
    required this.hue,
    required this.colors,
    required this.line,
    required this.playing,
    this.reveal,
    this.revealChanges,
    this.animateArtwork = false,
    this.split = false,
  });

  final CoverArt cover;

  /// 当前封面色相，换歌时已平滑过渡。
  final double hue;

  /// 应用当前的深浅色板。
  final EchoColors colors;

  /// 当前歌词行号；想在换行时给反馈的背景监听它，不要逐帧读播放位置。
  final ValueListenable<int> line;
  final bool playing;

  /// A live paged player can dim artwork as the user opens the lyrics.
  /// Standalone lyric previews are shown with the lyric veil already open.
  final double Function()? reveal;
  final Listenable? revealChanges;
  final bool animateArtwork, split;
}

/// 歌词样式自带的画面：铺在播放页后面的背景层和它交给文字、控件的颜色。
/// 背景不单独选，由 `LyricsStyle.backdrop` 决定；实现放在 `backdrops/`。
abstract class LyricsBackdrop {
  const LyricsBackdrop();

  /// 铺满整个播放页（封面页和歌词页共用），而不是翻到歌词页才淡入。
  /// 为 true 时 [surface] 的 `chrome` 从封面页起就生效。
  bool get coversPlayer => false;

  /// 交给歌词样式和播放页控件的颜色。
  LyricsSurface surface(EchoColors colors, double hue) =>
      LyricsSurface.fromColors(colors, hue);

  /// 铺满播放页的背景层，不接收点击。
  Widget build(BuildContext context, LyricsBackdropScene scene);
}
