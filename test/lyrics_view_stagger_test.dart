import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/lyrics/formats/lyrics_parser.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:echo_mobile/features/player/cover_lyric_caption.dart';
import 'package:echo_mobile/features/player/full_cover_chrome.dart';
import 'package:echo_mobile/features/player/poster_controls.dart';
import 'package:echo_mobile/features/player/scrapbook_cover_lyrics.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('注音、译文重复时只显示一次，空白罗马音回退到有效假名', () {
    const line = LyricLine(
      Duration.zero,
      '青い箱',
      translation: 'aoi hako',
      romanization: '   ',
      alternates: [
        LyricAlternate('romanization', 'aoi hako'),
        LyricAlternate('translation', 'aoi hako', language: 'zh'),
        LyricAlternate('translation', '蓝盒子', language: 'zh-Hans'),
      ],
    );
    expect(line.secondaryCaption('zh'), '蓝盒子');
    expect(line.companions(showPronunciation: true, showTranslation: true), [
      'aoi hako',
      '蓝盒子',
    ]);
    const fallback = LyricLine(
      Duration.zero,
      '青い箱',
      romanization: '  ',
      alternates: [LyricAlternate('kana', 'あおいはこ')],
    );
    expect(fallback.secondaryCaption(''), 'あおいはこ');
    const toned = LyricLine(Duration.zero, '紅、藍', translation: 'hung4, laam4!');
    expect(toned.translationIsReading, isTrue);
    for (final showTranslation in [true, false]) {
      expect(
        toned.companions(
          showPronunciation: true,
          showTranslation: showTranslation,
        ),
        ['hung4, laam4!'],
      );
    }
    expect(
      const LyricLine(
        Duration.zero,
        '紅藍',
        translation: 'go on',
      ).translationIsReading,
      isFalse,
    );
  });

  testWidgets('窄屏大字歌词翻到最后一字，暂停和回拖时与歌曲时钟一致', (tester) async {
    const line = LyricLine(
      Duration.zero,
      '一二三四五六七八九十甲乙丙丁戊己庚辛壬癸子丑寅卯辰巳午未申酉戌亥',
      translation: 'red blue green yellow white black orange pink violet',
      end: Duration(seconds: 8),
    );
    var now = Duration.zero;
    final clock = LyricsClock(lines: const [line], position: () => now);
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: SizedBox(
              width: 136,
              height: 68,
              child: CoverLyricCaption(
                line: line,
                clock: clock,
                style: const TextStyle(fontSize: 18),
              ),
            ),
          ),
        ),
      ),
    );
    List<String> visible() => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(CoverLyricCaption),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data!)
        .toList();
    final start = visible();
    expect(start[0], startsWith('一'));
    expect(start[1], startsWith('red'));
    await tester.pump(const Duration(seconds: 4));
    expect(visible(), start);
    final mainPages = <String>[];
    final translatedPages = <String>[];
    for (var i = 0; i < 32; i++) {
      now = Duration(milliseconds: i * 250);
      clock.sync();
      await tester.pump();
      final v = visible();
      if (mainPages.lastOrNull != v[0]) mainPages.add(v[0]);
      if (translatedPages.lastOrNull != v[1]) translatedPages.add(v[1]);
    }
    expect(mainPages.length, greaterThan(1));
    expect(mainPages.join(), line.text);
    expect(
      translatedPages.join().replaceAll(' ', ''),
      line.translation!.replaceAll(' ', ''),
    );
    now = Duration.zero;
    clock.sync();
    await tester.pump();
    expect(visible(), start);
    expect(tester.takeException(), isNull);
  });

  for (final width in [214.0, 280.0, 300.0]) {
    testWidgets('粤语长注音在 ${width}px 下随原文翻页，不留单个音节', (tester) async {
      const line = LyricLine(
        Duration.zero,
        '一二三四五六七八九十甲乙丙丁戊己庚辛壬癸',
        translation:
            'jat1 ji6 saam1 sei3 ng5 luk6 cat1 baat3 gau2 sap6 '
            'gaap3 jyut6 bing2 ding1 mou6 gei2 gang1 san1 jam4 gwai3',
        end: Duration(seconds: 6),
      );
      var now = Duration.zero;
      final clock = LyricsClock(lines: const [line], position: () => now);
      addTearDown(clock.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 68,
              child: CoverLyricCaption(
                line: line,
                clock: clock,
                style: const TextStyle(fontSize: 18),
              ),
            ),
          ),
        ),
      );
      final pages = <String>[];
      final readings = <String>[];
      for (var i = 0; i < 24; i++) {
        now = Duration(milliseconds: i * 250);
        clock.sync();
        await tester.pump();
        final visible = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(CoverLyricCaption),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data!)
            .toList();
        expect(visible, hasLength(2));
        expect(visible.first.length, greaterThan(1));
        expect(visible.last.split(' '), hasLength(visible.first.length));
        if (pages.lastOrNull != visible.first) {
          pages.add(visible.first);
          readings.add(visible.last);
        }
      }
      expect(pages.length, greaterThan(1));
      expect(pages.join(), line.text);
      expect(readings.join(' '), line.translation);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('海报和手帐封面同样显示所选第二行', (tester) async {
    const line = LyricLine(
      Duration.zero,
      'Blue',
      translation: '蓝色',
      romanization: 'bu ru',
    );
    final settings = SettingsController();
    final clock = LyricsClock(
      lines: const [line],
      position: () => Duration.zero,
    );
    addTearDown(settings.dispose);
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScope(
          settings: settings,
          child: Scaffold(
            body: SizedBox(
              width: 300,
              child: Column(
                children: [
                  PosterCoverLyrics(
                    lines: const [line],
                    clock: clock,
                    onTap: () {},
                  ),
                  ScrapbookCoverLyrics(
                    lines: const [line],
                    clock: clock,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('蓝色'), findsNWidgets(2));
    settings.set('lyricsPronunciation', true);
    await tester.pump();
    expect(find.text('蓝色'), findsNWidgets(2));
    settings.set('translation', false);
    await tester.pump();
    expect(find.text('bu ru'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('封面长句换行，流光和全屏封面遵守译文、注音开关', (tester) async {
    const line = LyricLine(
      Duration.zero,
      '青い箱の中に赤い箱',
      translation: '蓝盒子里有红盒子',
      romanization: 'aoi hako no naka ni akai hako',
    );
    final settings = SettingsController();
    final clock = LyricsClock(
      lines: const [line],
      position: () => Duration.zero,
    );
    addTearDown(settings.dispose);
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScope(
          settings: settings,
          child: Scaffold(
            body: SizedBox(
              width: 130,
              child: Column(
                children: [
                  const SizedBox(
                    height: 68,
                    child: CoverLyricCaption(
                      line: line,
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                  FullCoverLyricsPreview(
                    lines: const [line],
                    clock: clock,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text(line.translation!), findsNWidgets(2));
    for (final text in tester.widgetList<Text>(find.text(line.text))) {
      expect(text.maxLines, 2);
    }
    settings.set('lyricsPronunciation', true);
    await tester.pump();
    expect(find.text(line.romanization!), findsNWidgets(2));
    settings.setAll({'lyricsPronunciation': false, 'translation': false});
    await tester.pump();
    expect(find.text(line.translation!), findsNothing);
    expect(find.text(line.romanization!), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('双行日文只把能对上假名的分词作为读音，保留译文和明确标注', () {
    LyricLine pair(String text, String second) =>
        LyricsParser.parse('[00:01]$text\n[00:01]$second').lines.single;
    expect(pair('あおいそら', 'a o i so ra').displayReading, 'a o i so ra');
    expect(pair('テスト', 'te su to').displayReading, 'te su to');
    expect(pair('青い空', 'ao i sora').displayReading, 'ao i sora');
    expect(pair('君の歌', 'Kimi no uta!').displayReading, 'Kimi no uta!');
    expect(pair('君の歌', 'kimi no 、 uta').displayReading, isNull);
    expect(pair('君の歌', 'kimi no uta !').displayReading, isNull);
    expect(pair('君の歌', 'go no more').displayReading, isNull);
    expect(pair('君の歌', 'kimi to uta').displayReading, isNull);
    expect(pair('目と目', 'me to me').displayReading, isNull);
    expect(pair('目と目', 'Eye to Eye').displayReading, isNull);
    expect(pair('男と男', 'Man to Man').displayReading, isNull);
    expect(pair('風の音', 'Sound of the wind').displayReading, isNull);
    expect(pair('会える', 'I see you').displayReading, isNull);
    expect(pair('こちら', 'go to me').displayReading, isNull);
    expect(pair('君の歌', '你的歌').displayReading, isNull);
    expect(pair('君の歌', 'kimi no uta').secondaryCaption(''), 'kimi no uta');
    final punctuated = LyricsParser.parse(
      '[00:01]<00:01>君の<00:02>歌<00:03>！<00:04>\n'
      '[00:01]kimi no uta',
    ).lines.single;
    expect(punctuated.pronunciationOffsets(), [0, 5, 8, 11, 11]);
    const tagged = LyricLine(
      Duration.zero,
      '君の歌',
      translation: 'kimi no uta',
      alternates: [LyricAlternate('translation', 'kimi no uta')],
    );
    expect(tagged.displayReading, isNull);
    expect(
      const LyricLine(
        Duration.zero,
        '君の歌',
        translation: 'kimi no uta',
      ).displayReading,
      isNull,
    );
  });

  test('仅开启发音辅助时保留双行日文读音，隐藏普通译文', () {
    final lines = LyricsParser.parse(
      '[00:04]君の歌\n[00:04]kimi no uta\n'
      '[00:10]風の音\n[00:10]Sound of the wind',
    ).lines;
    List<String> readings(LyricLine line) =>
        line.companions(showPronunciation: true, showTranslation: false);
    expect(readings(lines.first), ['kimi no uta']);
    expect(readings(lines.last), isEmpty);
    expect(
      lines.first.companions(showPronunciation: false, showTranslation: false),
      isEmpty,
    );
  });

  testWidgets('双行日文读音按开关跟随原文，暂停回拖同步', (tester) async {
    final lines = LyricsParser.parse(
      '[00:01]<00:01>君<00:02>の<00:03>歌<00:04>\n'
      '[00:01]kimi no uta',
    ).lines;
    var now = const Duration(seconds: 2);
    final clock = LyricsClock(lines: lines, position: () => now);
    addTearDown(clock.dispose);
    Widget page(bool enabled) => MaterialApp(
      home: Scaffold(
        body: LyricsView(
          lines: lines,
          clock: clock,
          style: const AuroraLyrics(),
          surface: const LyricsSurface(
            ink: Colors.white,
            dim: Colors.grey,
            accent: Colors.pink,
          ),
          fontSize: 18,
          showTranslation: true,
          highlightRomanization: enabled,
          onSeek: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(page(true));
    final reading = tester
        .widgetList<LyricText>(find.byType(LyricText))
        .singleWhere((w) => w.line.text == 'kimi no uta')
        .line
        .sweep!;
    expect(reading.value, 5);
    now = const Duration(milliseconds: 1500);
    clock.sync();
    await tester.pump();
    expect(reading.value, 2.5);
    await tester.pumpWidget(page(false));
    expect(find.text('kimi no uta'), findsOneWidget);
  });

  testWidgets('双行粤语音节跟随原文扫色，普通英语译文不扫色', (tester) async {
    const row = LyricLine(
      Duration.zero,
      '红蓝白',
      translation: 'hung laam baak',
      end: Duration(seconds: 3),
    );
    const english = LyricLine(
      Duration.zero,
      '红蓝白',
      translation: 'red blue white',
    );
    expect(english.translationIsReading, isFalse);
    final clock = LyricsClock(
      lines: const [row],
      position: () => const Duration(seconds: 1),
    );
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(
            lines: const [row],
            clock: clock,
            style: const AuroraLyrics(),
            surface: const LyricsSurface(
              ink: Colors.white,
              dim: Colors.grey,
              accent: Colors.pink,
            ),
            fontSize: 18,
            showTranslation: true,
            showPronunciation: false,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    final reading = tester
        .widgetList<LyricText>(find.byType(LyricText))
        .singleWhere((w) => w.line.text == row.translation);
    expect(reading.line.sweep?.value, 5);
  });

  testWidgets('封面共用时钟时隐藏的歌词列表合并换行，翻开立即对齐', (tester) async {
    var now = Duration.zero;
    final lines = List.generate(
      60,
      (i) => LyricLine(Duration(seconds: i), 'Line $i'),
    );
    final clock = LyricsClock(lines: lines, position: () => now)..active = true;
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, on, child) => TickerMode(enabled: on, child: child!),
            child: LyricsView(
              lines: lines,
              clock: clock,
              style: const AuroraLyrics(),
              surface: const LyricsSurface(
                ink: Colors.white,
                dim: Colors.grey,
                accent: Colors.pink,
              ),
              fontSize: 22,
              onSeek: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    var builds = 0;
    final old = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = old);
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is LyricsView || element.widget is LyricText) builds++;
    };
    for (final i in [1, 2, 3, 15, 36]) {
      now = Duration(seconds: i);
      clock.sync();
      await tester.pump();
      expect(clock.value, i);
    }
    expect(builds, 0);
    visible.value = true;
    await tester.pump();
    final view = tester.getRect(find.byType(CustomScrollView));
    expect(
      tester.getCenter(find.text('Line 36')).dy,
      closeTo(view.top + view.height * const AuroraLyrics().anchor, 1),
    );
    clock.active = false;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('只有行时间时可单独高亮罗马音，原文与翻译不受影响', (tester) async {
    const lines = [
      LyricLine(
        Duration.zero,
        '真的爱你',
        romanization: 'zan dik oi nei',
        translation: 'A translation',
        end: Duration(seconds: 4),
      ),
    ];
    final clock = LyricsClock(
      lines: lines,
      position: () => const Duration(seconds: 1),
    );
    addTearDown(clock.dispose);
    Widget page(bool highlight) => MaterialApp(
      home: Scaffold(
        body: LyricsView(
          lines: lines,
          clock: clock,
          style: const AuroraLyrics(),
          surface: const LyricsSurface(
            ink: Colors.white,
            dim: Colors.grey,
            accent: Colors.pink,
          ),
          fontSize: 18,
          showTranslation: true,
          showPronunciation: true,
          estimateWordTiming: false,
          highlightRomanization: highlight,
          centered: highlight,
          onSeek: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(page(true));
    await tester.pump();
    final sweep = tester
        .widgetList<LyricText>(find.byType(LyricText))
        .singleWhere((w) => w.line.text == 'zan dik oi nei')
        .line
        .sweep;
    expect(sweep?.value, 4);
    final middle = tester.getCenter(find.byType(LyricsView)).dx;
    for (final text in ['真的爱你', 'A translation']) {
      expect(tester.getCenter(find.text(text)).dx, closeTo(middle, 1));
    }
    expect(
      tester.widget<Text>(find.text('A translation')).textAlign,
      TextAlign.center,
    );
    expect(
      tester
          .widgetList<LyricText>(find.byType(LyricText))
          .every((w) => w.line.centered),
      isTrue,
    );
    expect(find.text('真的爱你'), findsOneWidget);
    expect(find.text('A translation'), findsOneWidget);
    await tester.pumpWidget(page(false));
    await tester.pump();
    expect(find.text('zan dik oi nei'), findsOneWidget);
  });

  testWidgets('逐行时间可估算扫色，罗马音同步，翻译仍按整行显示', (tester) async {
    const lines = [
      LyricLine(
        Duration.zero,
        '夏空',
        romanization: 'natsuzora',
        translation: '夏日天空',
        end: Duration(seconds: 4),
      ),
    ];
    final clock = LyricsClock(
      lines: lines,
      position: () => const Duration(seconds: 2),
    );
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(
            lines: lines,
            clock: clock,
            style: const AuroraLyrics(),
            surface: const LyricsSurface(
              ink: Colors.white,
              dim: Colors.grey,
              accent: Colors.pink,
            ),
            fontSize: 18,
            estimateWordTiming: true,
            showPronunciation: true,
            showTranslation: true,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final sweeps = {
      for (final w in tester.widgetList<LyricText>(find.byType(LyricText)))
        w.line.text: w.line.sweep?.value,
    };
    expect(sweeps['夏空'], 1);
    expect(sweeps['natsuzora'], 4.5);
    expect(sweeps.containsKey('夏日天空'), isFalse);
    expect(find.text('夏日天空'), findsOneWidget);
  });

  testWidgets('最小字号也会完整换行，跟随按实际行高定位', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final long = '这句歌词很长，依然要从头到尾完整地显示出来。' * 3;
    final translation = 'The whole translation can wrap on narrow phones. ' * 4;
    final pronunciation = 'kono uta no yomi kata mo subete hyouji suru. ' * 3;
    final lines = [
      LyricLine(
        Duration.zero,
        long,
        translation: translation,
        romanization: pronunciation,
      ),
      const LyricLine(Duration(seconds: 5), '短句'),
      const LyricLine(Duration(seconds: 10), '下一句'),
    ];
    var now = Duration.zero;
    Duration? sought;
    final clock = LyricsClock(lines: lines, position: () => now);
    addTearDown(clock.dispose);
    final settings = SettingsController()
      ..setImportedLyricsFont('Imported test font');
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.light),
        builder: (_, child) => SettingsScope(settings: settings, child: child!),
        home: Scaffold(
          body: LyricsView(
            lines: lines,
            clock: clock,
            style: const AuroraLyrics(),
            surface: const LyricsSurface(
              ink: Color(0xFFFFFFFF),
              dim: Color(0xFFFFFFFF),
              accent: Color(0xFFFFB4A8),
            ),
            fontSize: 16,
            showTranslation: true,
            showPronunciation: true,
            // Inspect all three RenderParagraphs in the static layout here.
            // The animated pronunciation uses RenderLyricGlyphs, covered above.
            highlightRomanization: false,
            onSeek: (at) => sought = at,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final text in [long, pronunciation, translation]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
      expect(paragraph.text.style?.fontFamily, 'Imported test font');
      final start = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .single;
      final end = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: text.trimRight().length - 1,
              extentOffset: text.trimRight().length,
            ),
          )
          .single;
      expect(end.top, greaterThan(start.top));
      expect(end.bottom, lessThanOrEqualTo(paragraph.size.height));
    }
    settings.setImportedLyricsFont(null);
    await tester.pumpAndSettle();
    for (final text in [long, pronunciation, translation]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
      expect(paragraph.text.style?.fontFamily, 'sans-serif');
      expect(paragraph.text.style?.fontFamilyFallback, isNull);
    }
    final next = find.text('短句');
    await tester.tap(next);
    expect(sought, lines[1].at);
    now = lines[1].at;
    clock.sync();
    await tester.pumpAndSettle();
    expect(tester.getCenter(next).dy, closeTo(1100 * .3, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('调整字号和系统行距后还能翻到句尾，换歌时重新跟随', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final long = List.filled(8, 'A long lyric on a narrow screen.').join('\n');
    final firstLines = [
      const LyricLine(Duration.zero, 'First line'),
      LyricLine(const Duration(seconds: 5), long, translation: 'Translation'),
    ];
    final secondLines = [
      const LyricLine(Duration.zero, 'New song'),
      const LyricLine(Duration(seconds: 5), 'New song at playback position'),
    ];
    LyricsClock makeClock(List<LyricLine> lines) {
      final clock = LyricsClock(
        lines: lines,
        position: () => const Duration(seconds: 5),
      );
      addTearDown(clock.dispose);
      return clock;
    }

    final originalClock = makeClock(firstLines);
    final newClock = makeClock(secondLines);
    Future<void> show(
      LyricsClock clock,
      double size, {
      double? lineHeight,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                textScaler: const TextScaler.linear(1.2),
                lineHeightScaleFactorOverride: lineHeight,
                boldText: true,
              ),
              child: LyricsView(
                lines: clock.lines,
                clock: clock,
                style: const AuroraLyrics(),
                surface: const LyricsSurface(
                  ink: Color(0xFFFFFFFF),
                  dim: Color(0xFFFFFFFF),
                  accent: Color(0xFFFFB4A8),
                ),
                fontSize: size,
                showTranslation: true,
                onSeek: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final lyric = find.text(long);
    await show(originalClock, 16);
    final originalHeight = tester.getSize(lyric).height;
    await show(originalClock, 30, lineHeight: 1.8);
    expect(tester.getSize(lyric).height, greaterThan(originalHeight));
    final paragraph = tester.renderObject<RenderParagraph>(lyric);
    final end = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: long.length - 1, extentOffset: long.length),
        )
        .single;
    expect(end.bottom, lessThanOrEqualTo(paragraph.size.height));
    expect(tester.getTopLeft(lyric).dy, inInclusiveRange(0, 480));

    final tail = tester.getTopLeft(lyric).dy + end.bottom;
    expect(tail, greaterThan(480));
    final drag = await tester.startGesture(const Offset(150, 320));
    await drag.moveBy(const Offset(0, -30));
    await drag.moveBy(Offset(0, 340 - tail));
    await tester.pump();
    expect(
      tester.getTopLeft(lyric).dy + end.bottom,
      inInclusiveRange(270, 400),
    );
    await drag.up();

    await show(newClock, 30, lineHeight: 1.8);
    expect(
      tester.getTopLeft(find.text('New song at playback position')).dy,
      closeTo(
        480 * .3 -
            const AuroraLyrics().rowExtent(30) / 2 +
            const AuroraLyrics().lineVerticalInset / 2,
        1,
      ),
    );
    expect(find.text(long), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词页切换译文语言并单独显示发音', (tester) async {
    const lines = [
      LyricLine(
        Duration.zero,
        '原文',
        translation: 'Default translation',
        alternates: [
          LyricAlternate('translation', '訳文', language: 'ja'),
          LyricAlternate('kana', 'げんぶん'),
        ],
      ),
    ];
    final clock = LyricsClock(lines: lines, position: () => Duration.zero);
    addTearDown(clock.dispose);
    Future<void> show(String language, {bool pronunciation = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LyricsView(
                lines: lines,
                clock: clock,
                style: const AuroraLyrics(),
                surface: const LyricsSurface(
                  ink: Color(0xFFFFFFFF),
                  dim: Color(0xFFFFFFFF),
                  accent: Color(0xFFFFB4A8),
                ),
                fontSize: 22,
                showTranslation: true,
                translationLanguage: language,
                showPronunciation: pronunciation,
                onSeek: (_) {},
              ),
            ),
          ),
        );
    await show('');
    expect(find.text('Default translation'), findsOneWidget);
    expect(find.text('げんぶん'), findsNothing);
    await show('ja', pronunciation: true);
    await tester.pump();
    expect(find.text('原文'), findsOneWidget);
    expect(find.text('訳文'), findsOneWidget);
    expect(find.text('げんぶん'), findsOneWidget);
    expect(find.text('Default translation'), findsNothing);
  });

  testWidgets('相邻两行保持清晰，手动翻看期间取消所有行的模糊', (tester) async {
    final lines = [
      for (var i = 0; i < 24; i++) LyricLine(Duration(seconds: i), '第$i行'),
    ];
    final clock = LyricsClock(
      lines: lines,
      position: () => const Duration(seconds: 6),
    );
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(
            lines: lines,
            clock: clock,
            style: const AuroraLyrics(),
            surface: const LyricsSurface(
              ink: Colors.white,
              dim: Colors.grey,
              accent: Colors.pink,
            ),
            fontSize: 22,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    bool blurred(int i) => tester
        .widget<ImageFiltered>(
          find.ancestor(
            of: find.text('第$i行'),
            matching: find.byType(ImageFiltered),
          ),
        )
        .enabled;
    for (var i = 4; i <= 8; i++) {
      expect(blurred(i), isFalse);
    }
    expect(blurred(9), isTrue);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -130));
    await tester.pumpAndSettle();
    expect(blurred(9), isFalse);
    expect(
      tester
          .widgetList<ImageFiltered>(find.byType(ImageFiltered))
          .every((filter) => !filter.enabled),
      isTrue,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(blurred(9), isTrue);
  });

  testWidgets('关闭动效时换行和手动翻看后恢复跟随都直接定位', (tester) async {
    var now = const Duration(seconds: 6);
    final lines = [
      for (var i = 0; i < 24; i++) LyricLine(Duration(seconds: i), '第$i行'),
    ];
    final clock = LyricsClock(lines: lines, position: () => now);
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: LyricsView(
              lines: lines,
              clock: clock,
              style: const AuroraLyrics(),
              surface: const LyricsSurface(
                ink: Colors.white,
                dim: Colors.grey,
                accent: Colors.pink,
              ),
              fontSize: 22,
              onSeek: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double center(int i) => tester.getCenter(find.text('第$i行')).dy;
    final anchor = center(6);
    now = const Duration(seconds: 7);
    clock.sync();
    await tester.pump();
    expect(center(7), closeTo(anchor, 1));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -170));
    await tester.pumpAndSettle();
    expect(center(7), lessThan(anchor - 50));
    await tester.pump(const Duration(seconds: 3));
    expect(center(7), closeTo(anchor, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('换行时下面几行依次晚到，滚完后都回到原位', (tester) async {
    var now = Duration.zero;
    final lines = [
      for (var i = 0; i < 12; i++) LyricLine(Duration(seconds: i * 5), '第$i行'),
    ];
    final clock = LyricsClock(lines: lines, position: () => now);
    addTearDown(clock.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(
            lines: lines,
            clock: clock,
            style: const AuroraLyrics(),
            surface: const LyricsSurface(
              ink: Color(0xFFFFFFFF),
              dim: Color(0xFFFFFFFF),
              accent: Color(0xFFFFB4A8),
            ),
            fontSize: 22,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    final row = top('第2行') - top('第1行');

    now = const Duration(seconds: 5);
    clock.sync();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 滚动途中：越往后的行落后越多，间距被拉开。
    final near = top('第3行') - top('第2行');
    final far = top('第5行') - top('第4行');
    expect(near, greaterThan(row));
    expect(far, greaterThan(row));
    expect(top('第4行') - top('第2行'), greaterThan(row * 2));

    await tester.pumpAndSettle();
    expect(top('第3行') - top('第2行'), moreOrLessEquals(row, epsilon: .5));
    expect(top('第6行') - top('第5行'), moreOrLessEquals(row, epsilon: .5));
  });

  testWidgets('长歌词首屏和跨段定位只测量当前行附近', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lines = [
      for (var i = 0; i < 400; i++)
        LyricLine(
          Duration(seconds: i),
          'Line $i',
          translation: 'Translation $i',
        ),
    ];
    var now = const Duration(seconds: 240);
    final clock = LyricsClock(lines: lines, position: () => now);
    addTearDown(clock.dispose);
    final style = _MeasuredLyrics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(
            lines: lines,
            clock: clock,
            style: style,
            surface: const LyricsSurface(
              ink: Color(0xFFFFFFFF),
              dim: Color(0xFFFFFFFF),
              accent: Color(0xFFFFB4A8),
            ),
            fontSize: 22,
            showTranslation: true,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    void expectAnchor(int index) {
      final row = find.ancestor(
        of: find.text('Line $index'),
        matching: find.byWidgetPredicate(
          (widget) => widget is SizedBox && widget.key is GlobalKey,
        ),
      );
      expect(
        tester.getTopLeft(row).dy,
        closeTo(640 * style.anchor - style.rowExtent(22) / 2, 1),
      );
      expect(tester.takeException(), isNull);
    }

    expectAnchor(240);
    expect(style.measurements, lessThan(100));

    now = const Duration(seconds: 239);
    clock.sync();
    await tester.pumpAndSettle();
    expectAnchor(239);

    final beforeSeek = style.measurements;
    now = const Duration(seconds: 60);
    clock.sync();
    await tester.pumpAndSettle();
    expectAnchor(60);
    expect(style.measurements - beforeSeek, lessThan(100));
  });
}

class _MeasuredLyrics extends AuroraLyrics {
  int measurements = 0;

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) {
    measurements++;
    return super.lineTextStyle(fontSize, current: current);
  }
}
