import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../chat/chat_tone.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';
import '../lyrics_surface.dart';

/// 消息：整页聊天播放界面（见 `chat/chat_page.dart`）。选中后播放页不再分封面与歌词两页，
/// 配色按封面色相由 [ChatTone] 决定。
///
/// [buildLine] 只在别处借用样式画单行时使用（样式页、逐字高亮页的预览），画成一条气泡。
class ChatLyrics extends LyricsStyle {
  const ChatLyrics();

  @override
  String get name => '消息';

  @override
  String get description => '整页聊天界面，歌词像消息一样打出来';

  @override
  bool get ownsPlayer => true;

  @override
  LyricsPreviewTone previewTone(EchoColors colors, double hue) {
    final tone = ChatTone.of(colors.brightness, hue);
    return (
      background: tone.bg,
      surface: LyricsSurface(ink: tone.litInk, dim: tone.ink, accent: tone.lit),
    );
  }

  /// 最新一句停在下方，像聊天记录。
  @override
  double get anchor => .7;

  @override
  EdgeInsets get padding => const EdgeInsets.fromLTRB(16, 0, 72, 0);

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        fontSize: fontSize * .72,
        height: 1.3,
        fontFamilyFallback: const ['EchoUiSC'],
      );

  @override
  double lineHorizontalInset(double fontSize, {required bool current}) => 28;

  @override
  double get lineVerticalInset => 16;

  @override
  Gradient? get edgeFade => const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0xFF000000)],
    stops: [0, .22],
  );

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final s = line.surface;
    final past = line.offset < 0;
    final future = line.offset > 0;
    return AnimatedOpacity(
      opacity: future ? 0 : 1,
      duration: const Duration(milliseconds: 320),
      child: Align(
        alignment: Alignment.centerLeft,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: line.current ? s.accent : s.dim.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(18),
          ),
          child: DefaultTextStyle.merge(
            style: lineTextStyle(
              line.fontSize,
              current: line.current,
            ).copyWith(color: past ? s.dim.withValues(alpha: .8) : s.ink),
            child: LyricText(line, restOpacity: .3),
          ),
        ),
      ),
    );
  }
}
