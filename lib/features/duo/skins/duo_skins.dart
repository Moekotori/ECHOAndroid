import '../../lyrics/backdrops/retro_player_backdrop.dart' show RetroPlayerLook;
import '../../lyrics/lyrics_style.dart';
import '../../lyrics/styles/catbot_style.dart';
import '../../lyrics/styles/chat_style.dart';
import '../../lyrics/styles/hyperlane_style.dart';
import '../../lyrics/styles/retro_player_lyrics.dart';
import '../../lyrics/styles/terminal_style.dart';
import '../duo_skin.dart';
import 'duo_skin_catbot.dart';
import 'duo_skin_chat.dart';
import 'duo_skin_hyperlane.dart';
import 'duo_skin_metro.dart';
import 'duo_skin_phosphor.dart';
import 'duo_skin_terminal_code.dart';

/// 用户选的整页样式在上屏的无控件拼装。Afterglow（整页文字 PV）与插件样式
/// 不拼，返回空走面板回落；回落的流光由播放页压好传来。
///
/// 静态歌词：列表型的样式找正文里最大的列表滚一屏；歌词台与车厢屏只有
/// 一两句，改走合成时间轴推进行号。
DuoSkinSpec? duoSkinFor(LyricsStyle style) => switch (style) {
  ChatLyrics() => DuoSkinSpec(
    mode: DuoStaticMode.list,
    build: (context, track, lines, clock, loading) => DuoChatSkin(
      track: track,
      lines: lines,
      clock: clock,
      loading: loading,
    ),
  ),
  TerminalLyrics() => DuoSkinSpec(
    mode: DuoStaticMode.list,
    build: (context, track, lines, clock, loading) => DuoTerminalCodeSkin(
      track: track,
      lines: lines,
      clock: clock,
      loading: loading,
    ),
  ),
  CatbotLyrics() => DuoSkinSpec(
    // 歌词台同屏显示当前句与下一句，翻一页推进两句正好不漏行。
    mode: DuoStaticMode.line,
    step: 2,
    build: (context, track, lines, clock, loading) => DuoCatbotSkin(
      track: track,
      lines: lines,
      clock: clock,
      loading: loading,
    ),
  ),
  HyperlaneLyrics(look: final look) => DuoSkinSpec(
    mode: DuoStaticMode.list,
    topOnFirstFrame: true,
    build: (context, track, lines, clock, loading) => DuoHyperlaneSkin(
      look: look,
      track: track,
      lines: lines,
      clock: clock,
      loading: loading,
    ),
  ),
  RetroPlayerLyrics(look: RetroPlayerLook.metro) => DuoSkinSpec(
    // 车厢屏显示当前句与上下各几句。
    mode: DuoStaticMode.line,
    step: 4,
    build: (context, track, lines, clock, loading) => DuoMetroSkin(
      track: track,
      lines: lines,
      clock: clock,
      loading: loading,
    ),
  ),
  RetroPlayerLyrics(look: RetroPlayerLook.terminal) => DuoSkinSpec(
    mode: DuoStaticMode.list,
    build: (context, track, lines, clock, loading) => DuoPhosphorSkin(
      track: track,
      lines: lines,
      clock: clock,
      loading: loading,
    ),
  ),
  _ => null,
};
