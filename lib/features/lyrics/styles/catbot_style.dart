import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../catbot/catbot_tone.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';
import '../lyrics_surface.dart';

/// CatBot:3：整页音频舞台（见 `catbot/catbot_page.dart`），封面圆环、频谱、波形与歌词台合在一页，
/// 选中后播放页不再翻页，配色由舞台自己决定。
///
/// [buildLine] 只在别处借用样式画单行时使用（例如样式页预览），按舞台的字体和配色画。
class CatbotLyrics extends LyricsStyle {
  const CatbotLyrics();

  static const id = 'CatBot:3';

  @override
  String get name => id;

  @override
  String get description => '整页音频舞台';

  @override
  bool get ownsPlayer => true;

  @override
  LyricsPreviewTone previewTone(EchoColors colors, double hue) {
    final tone = CatbotTone.of(colors.brightness);
    return (
      background: tone.bg,
      surface: LyricsSurface(
        ink: tone.primary,
        dim: tone.p(.55),
        accent: tone.accent,
      ),
    );
  }

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      catbotText(
        fontSize * .86,
        const Color(0xFFFFFFFF),
        weight: current ? FontWeight.w600 : FontWeight.w400,
      ).copyWith(inherit: false);

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final s = line.surface;
    return Align(
      alignment: Alignment.centerLeft,
      child: DefaultTextStyle(
        style: lineTextStyle(
          line.fontSize,
          current: line.current,
        ).copyWith(color: line.current ? s.ink : s.dim),
        child: Row(
          children: [
            Container(
              width: 3,
              height: line.fontSize,
              color: line.current ? s.accent : const Color(0x00000000),
            ),
            SizedBox(width: line.fontSize * .6),
            Expanded(child: LyricText(line)),
          ],
        ),
      ),
    );
  }
}
