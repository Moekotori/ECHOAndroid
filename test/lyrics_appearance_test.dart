import 'package:echo_mobile/design/theme.dart' show systemFontFamily;
import 'package:echo_mobile/features/lyrics/backdrops/aurora_backdrop.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_look.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:echo_mobile/features/lyrics/styles/jizura_style.dart';
import 'package:echo_mobile/features/lyrics/styles/terminal_style.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('内置歌词样式不覆盖系统字体和缺字回退', () {
    for (final style in LyricsAppearance.styles) {
      // Terminal 的独立正文样式不继承主题，需显式使用同一个系统字族。
      for (final current in [true, false]) {
        final text = style.lineTextStyle(22, current: current);
        expect(
          text.fontFamily,
          style is TerminalLyrics ? systemFontFamily : null,
          reason: style.name,
        );
        expect(text.fontFamilyFallback, isNull, reason: style.name);
      }
      for (final text in [
        style.alternateTextStyle(22),
        ?style.lineCaptionStyle,
      ]) {
        expect(text.fontFamily, isNull, reason: style.name);
        expect(text.fontFamilyFallback, isNull, reason: style.name);
      }
    }
  });

  test('背景由样式自带', () {
    final aurora = LyricsAppearance.resolve(style: '流光');
    expect(aurora.backdrop, isA<AuroraBackdrop>());
  });

  test('样式分类完整且互斥，Hyperlane 使用 PC 端存档 ID', () {
    final all = LyricsStyleGroup.all.styles;
    final grouped = LyricsStyleGroup.values
        .where((group) => group != LyricsStyleGroup.all)
        .expand((group) => group.styles);
    expect(grouped, unorderedEquals(all));
    expect(all.map((s) => s.name).toSet(), hasLength(all.length));
    final scenes = LyricsStyleGroup.hyperlane.styles;
    expect(scenes.map((s) => s.name), HyperlaneLook.values.map((s) => s.name));
    for (final style in scenes) {
      final settings = SettingsController(initial: {'lyricsStyle': style.name});
      addTearDown(settings.dispose);
      expect(LyricsAppearance.of(settings).style, same(style));
      expect(style.ownsPlayer, isTrue);
    }
  });

  test('未知或已删除的样式回到流光', () {
    for (final old in [
      '旧样式',
      '经典',
      '居中',
      '纸页',
      'afterglow_mist',
      'afterglow_night',
      'pixel_handheld',
    ]) {
      final look = LyricsAppearance.resolve(style: old);
      expect(look.style, isA<AuroraLyrics>());
      expect(look.backdrop, isA<AuroraBackdrop>());
    }
    expect(LyricsAppearance.styles.map((s) => s.name), [
      '流光',
      'Afterglow',
      'full_cover',
      '地铁线路',
      '终端',
      '沉浸风格',
      '唱片内页',
      '消息',
      'Terminal Code',
      'CatBot:3',
      'hyperlaneSp',
      'starflow',
      'prismFlip',
      'mirrorPulse',
      'type_poster',
      'scrapbook',
      'halftone',
      'pixel_mosaic',
      'contours',
      'dither',
      'glyph_field',
      'groove_spiral',
    ]);
  });

  test('旧名「字面」读作 Afterglow', () {
    expect(LyricsAppearance.resolve(style: '字面').style, isA<JizuraLyrics>());
  });

  test('设置默认值能解析', () {
    final look = LyricsAppearance.of(SettingsController());
    expect(look.style, isA<AuroraLyrics>());
    expect(look.backdrop, isA<AuroraBackdrop>());
    expect(look.backdrop.coversPlayer, isTrue);
    expect(look.style.lineOnCover, isTrue);
  });

  test('旧 Android 样式 ID 对应已有样式', () {
    const expected = {
      'classic': '沉浸风格',
      'mist': '沉浸风格',
      'record_sleeve': '唱片内页',
      'paper': '唱片内页',
      'terminal': '终端',
      'metro_line': '地铁线路',
      'chat_thread': '消息',
    };
    for (final MapEntry(key: id, value: name) in expected.entries) {
      expect(LyricsAppearance.resolve(style: id).style.name, name);
    }
  });

  test('歌词时钟按位置和延后量换行', () {
    var now = Duration.zero;
    final clock = LyricsClock(
      lines: const [
        LyricLine(Duration.zero, 'a'),
        LyricLine(Duration(seconds: 10), 'b'),
        LyricLine(Duration(seconds: 20), 'c'),
      ],
      position: () => now,
    );
    addTearDown(clock.dispose);
    expect(clock.value, 0);
    now = const Duration(seconds: 15);
    clock.sync();
    expect(clock.value, 1);
    clock.delay = const Duration(seconds: 6);
    clock.sync();
    expect(clock.value, 0);
    // 开头被延后量推到负数时停在第一行。
    now = Duration.zero;
    clock.sync();
    expect(clock.now.isNegative, isTrue);
    expect(clock.value, 0);
  });
}
