import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';
import '../lyrics_surface.dart';
import '../terminal/terminal_tone.dart';

/// Terminal Code：整页终端播放界面（见 `terminal/terminal_page.dart`），
/// 选中后播放页不再分封面与歌词两页，配色由终端页自己决定。
///
/// [buildLine] 只在别处借用样式画单行时使用（例如插件预览），按等宽字体画。
class TerminalLyrics extends LyricsStyle {
  const TerminalLyrics();

  @override
  String get name => 'Terminal Code';

  @override
  String get description => '整页终端播放界面';

  @override
  bool get ownsPlayer => true;

  /// 终端页整页自绘，预览用它的配色。
  @override
  LyricsPreviewTone previewTone(EchoColors colors, double hue) {
    final tone = TerminalTone.of(colors.brightness);
    return (
      background: tone.bg,
      surface: LyricsSurface(
        ink: tone.text,
        dim: tone.muted,
        accent: tone.accent,
      ),
    );
  }

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      terminalText(
        fontSize * .8,
        const Color(0xFFFFFFFF),
        weight: current ? FontWeight.w500 : null,
      ).copyWith(inherit: false);

  @override
  double lineHorizontalInset(double fontSize, {required bool current}) =>
      fontSize;

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final s = line.surface;
    return Align(
      alignment: Alignment.centerLeft,
      child: DefaultTextStyle(
        style: lineTextStyle(
          line.fontSize,
          current: line.current,
        ).copyWith(color: line.current ? s.ink : s.dim.withValues(alpha: .45)),
        child: Row(
          children: [
            SizedBox(
              width: line.fontSize,
              child: Text(
                line.current ? '❯' : '',
                style: TextStyle(color: s.accent),
              ),
            ),
            Expanded(child: LyricText(line)),
          ],
        ),
      ),
    );
  }
}
