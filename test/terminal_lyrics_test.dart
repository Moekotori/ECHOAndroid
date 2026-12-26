import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_chrome.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_page.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Terminal Code owns the player', () {
    final look = LyricsAppearance.resolve(style: 'Terminal Code');
    expect(look.style.ownsPlayer, isTrue);
    expect(LyricsAppearance.styles.first.ownsPlayer, isFalse);
  });

  Future<void> pump(
    WidgetTester tester, {
    Size? size,
    List<LyricLine> lines = const [],
    bool loading = false,
    List<String>? ran,
    List<Duration>? seeks,
  }) async {
    tester.view.physicalSize = size ?? const Size(1080, 2340);
    tester.view.devicePixelRatio = size == null ? 2.75 : 1;
    addTearDown(tester.view.reset);
    final clock = LyricsClock(
      lines: lines,
      position: () => const Duration(seconds: 36),
    );
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalLyricsPage(
            track: const TerminalTrack(id: 'a', title: '站台', artist: '样例歌手'),
            lines: lines,
            lyricsLoading: loading,
            clock: clock,
            playing: false,
            duration: const Duration(minutes: 3),
            upNext: const [TerminalTrack(id: 'b', title: '河边', artist: '')],
            mode: 'loop all',
            signal: const TerminalSignal(verdict: 'exclusive', path: 'FLAC'),
            commands: [
              TerminalCommand('/queue', 'Show the play queue', () {
                ran?.add('/queue');
              }),
            ],
            onToggle: () {},
            onPrevious: () {},
            onNext: () {},
            onSeek: (to) => seeks?.add(to),
            onClose: () {},
            onCycleMode: () {},
            onOpenQueue: () {},
            onOpenSignal: () {},
            onMore: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Terminal Code 按下后第二指介入，点按与拖动都不提交', (tester) async {
    final seeks = <Duration>[];
    await pump(tester, seeks: seeks);
    final rect = tester.getRect(find.byType(TerminalPlayhead));
    final at = rect.bottomCenter - const Offset(0, 12);
    for (final drag in [false, true]) {
      final first = await tester.startGesture(at);
      final second = await tester.startGesture(const Offset(8, 8));
      await second.up();
      if (drag) await first.moveBy(const Offset(50, 0));
      await first.up();
      await tester.pump();
      expect(seeks, isEmpty);
    }
    await tester.tapAt(at);
    await tester.pump();
    expect(seeks, [const Duration(seconds: 90)]);
  });

  for (final size in [
    const Size(320, 568),
    const Size(568, 320),
    const Size(390, 844),
  ]) {
    testWidgets('Terminal Code 大字体 $size 保留歌词和播放进度', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.35;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final seeks = <Duration>[];
      await pump(tester, size: size, lines: sampleLyrics, seeks: seeks);
      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Synced ${sampleLyrics.length} lines'),
        findsOneWidget,
      );
      final rect = tester.getRect(find.byType(TerminalPlayhead));
      expect(rect.bottom, lessThanOrEqualTo(size.height));
      await tester.tapAt(rect.bottomCenter - const Offset(0, 12));
      await tester.pump();
      expect(seeks, [const Duration(seconds: 90)]);
    });
  }

  testWidgets('shows reading, empty and synced lyrics states', (tester) async {
    await pump(tester, loading: true);
    expect(find.text('Looking in tags and .lrc files'), findsOneWidget);

    await pump(tester);
    expect(find.text('No lyrics found for this track'), findsOneWidget);
    expect(find.text('河边'), findsOneWidget);

    await pump(tester, lines: sampleLyrics);
    expect(
      find.textContaining('Synced ${sampleLyrics.length} lines'),
      findsOneWidget,
    );
  });

  testWidgets('prompt opens the command palette and runs a command', (
    tester,
  ) async {
    final ran = <String>[];
    await pump(tester, lines: sampleLyrics, ran: ran);
    await tester.tap(find.textContaining('Try "'));
    await tester.pumpAndSettle();
    expect(find.text('/cost'), findsOneWidget);

    await tester.tap(find.text('/queue'));
    await tester.pumpAndSettle();
    expect(ran, ['/queue']);
    expect(find.text('Commands'), findsNothing);
  });
}
