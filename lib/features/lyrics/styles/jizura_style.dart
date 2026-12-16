import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';
import '../lyrics_surface.dart';

/// Afterglow：整页文字 PV（见 `jizura/jizura_page.dart`），由随附的 JIZURA 引擎按同步歌词排镜头。
/// 选中后播放页不再翻页，配色随引擎当前的方案变化。
///
/// [buildLine] 只在别处借用样式画单行时使用（例如样式页预览），按粗黑体居中画。
class JizuraLyrics extends LyricsStyle {
  const JizuraLyrics();

  static const id = 'Afterglow';

  @override
  String get name => id;

  @override
  String get description => '整页文字 PV（JIZURA）';

  @override
  bool get ownsPlayer => true;

  @override
  bool get special => true;

  @override
  LyricsPreviewTone previewTone(EchoColors colors, double hue) => (
    background: const Color(0xFF0B0B0F),
    surface: const LyricsSurface(
      ink: Color(0xFFF4F1EA),
      dim: Color(0x80F4F1EA),
      accent: Color(0xFFFF3D6E),
    ),
  );

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        fontSize: fontSize * (current ? 1.15 : .9),
        fontWeight: current ? FontWeight.w900 : FontWeight.w500,
        height: 1.15,
        letterSpacing: current ? -.5 : 0,
      );

  @override
  TextAlign get alternateAlign => TextAlign.center;

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final s = line.surface;
    return Center(
      child: DefaultTextStyle(
        textAlign: TextAlign.center,
        style: lineTextStyle(
          line.fontSize,
          current: line.current,
        ).copyWith(color: line.current ? s.ink : s.dim),
        child: LyricText(line),
      ),
    );
  }
}
