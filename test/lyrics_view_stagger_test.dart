import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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
