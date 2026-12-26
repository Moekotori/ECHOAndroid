import 'package:material_ui/material_ui.dart';

import '../settings/settings_controller.dart';
import 'hyperlane/hyperlane_look.dart';
import 'lyrics_backdrop.dart';
import 'lyrics_style.dart';
import 'styles/aurora_style.dart';
import 'styles/catbot_style.dart';
import 'styles/chat_style.dart';
import 'styles/hyperlane_style.dart';
import 'styles/legacy_lyrics_look.dart';
import 'styles/legacy_player_lyrics.dart';
import 'styles/retro_player_lyrics.dart';
import 'styles/jizura_style.dart';
import 'styles/terminal_style.dart';
import 'backdrops/retro_player_backdrop.dart';

/// 分类只筛选画廊，设置、备份和插件仍以完整的样式表解析。
enum LyricsStyleGroup {
  all,
  hyperlane,
  classic,
  themed,
  artwork;

  static LyricsStyleGroup of(LyricsStyle style) => switch (style) {
    HyperlaneLyrics() => hyperlane,
    AuroraLyrics() ||
    RetroPlayerLyrics(
      look: RetroPlayerLook.immersive || RetroPlayerLook.sleeve,
    ) ||
    LegacyPlayerLyrics(look: LegacyLyricsLook.fullCover) => classic,
    LegacyPlayerLyrics(:final look) when look.isFullBleed => artwork,
    _ => themed,
  };

  List<LyricsStyle> get styles => this == all
      ? LyricsAppearance.styles
      : [
          for (final style in LyricsAppearance.styles)
            if (of(style) == this) style,
        ];
}

/// 已选的歌词样式。背景不单独选，由样式自带（[LyricsStyle.backdrop]）。
@immutable
class LyricsAppearance {
  const LyricsAppearance._(this.style);

  /// 设置里的键。
  static const styleKey = 'lyricsStyle';

  /// 第一项是默认值。
  static const styles = <LyricsStyle>[
    AuroraLyrics(),
    JizuraLyrics(),
    LegacyPlayerLyrics(LegacyLyricsLook.fullCover),
    RetroPlayerLyrics(RetroPlayerLook.metro),
    RetroPlayerLyrics(RetroPlayerLook.terminal),
    RetroPlayerLyrics(RetroPlayerLook.immersive),
    RetroPlayerLyrics(RetroPlayerLook.sleeve),
    ChatLyrics(),
    TerminalLyrics(),
    CatbotLyrics(),
    HyperlaneLyrics(HyperlaneLook.hyperlaneSp),
    HyperlaneLyrics(HyperlaneLook.starflow),
    HyperlaneLyrics(HyperlaneLook.prismFlip),
    HyperlaneLyrics(HyperlaneLook.mirrorPulse),
    LegacyPlayerLyrics(LegacyLyricsLook.typePoster),
    LegacyPlayerLyrics(LegacyLyricsLook.scrapbook),
    LegacyPlayerLyrics(LegacyLyricsLook.halftone),
    LegacyPlayerLyrics(LegacyLyricsLook.pixelMosaic),
    LegacyPlayerLyrics(LegacyLyricsLook.contours),
    LegacyPlayerLyrics(LegacyLyricsLook.dither),
    LegacyPlayerLyrics(LegacyLyricsLook.glyphField),
    LegacyPlayerLyrics(LegacyLyricsLook.grooveSpiral),
  ];

  /// 设置页「样式」的选项。
  static final styleOptions = [for (final s in styles) (s.name, s.description)];

  /// 未知名字（含已删除的样式）回到默认的流光。
  factory LyricsAppearance.resolve({
    required String style,
    LyricsStyle? pluginStyle,
  }) => LyricsAppearance._(
    pluginStyle ??
        styles.firstWhere(
          (entry) => entry.name == _legacyName(style),
          orElse: () => styles[0],
        ),
  );

  static String _legacyName(String style) => switch (style) {
    'classic' || 'mist' => RetroPlayerLyrics.immersive,
    'record_sleeve' || 'paper' => RetroPlayerLyrics.sleeve,
    'terminal' => RetroPlayerLyrics.terminal,
    'metro_line' => RetroPlayerLyrics.metro,
    'chat_thread' => '消息',
    '字面' => JizuraLyrics.id,
    _ => style,
  };

  factory LyricsAppearance.of(
    SettingsController s, {
    LyricsStyle? pluginStyle,
  }) => LyricsAppearance.resolve(
    style: s.text(styleKey),
    pluginStyle: pluginStyle,
  );

  final LyricsStyle style;

  /// 样式自带的画面。
  LyricsBackdrop get backdrop => style.backdrop;
}
