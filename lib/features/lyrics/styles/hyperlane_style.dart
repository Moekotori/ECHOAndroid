import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../hyperlane/hyperlane_look.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';

/// 整页频谱舞台。点开完整歌词和逐字预览时仍使用通用的歌词排版与时钟。
class HyperlaneLyrics extends LyricsStyle {
  const HyperlaneLyrics(this.look);
  final HyperlaneLook look;

  @override
  String get name => look.name;

  @override
  bool get ownsPlayer => true;

  @override
  LyricsPreviewTone previewTone(EchoColors colors, double hue) {
    final ink = HyperlaneInk(look, hue);
    return (background: ink.shade, surface: ink.surface);
  }

  @override
  TextAlign get alternateAlign =>
      look == HyperlaneLook.hyperlaneSp ? TextAlign.start : TextAlign.center;

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        fontSize: fontSize,
        height: 1.28,
        fontWeight: current ? FontWeight.w700 : FontWeight.w500,
      );

  @override
  Widget buildLine(BuildContext context, LyricLineState line) =>
      DefaultTextStyle.merge(
        textAlign: alternateAlign,
        style: lineTextStyle(
          line.fontSize,
          current: line.current,
        ).copyWith(color: line.current ? line.surface.ink : line.surface.dim),
        child: SizedBox(width: double.infinity, child: LyricText(line)),
      );
}
