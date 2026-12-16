import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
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
    List<LyricLine> lines = const [],
    bool loading = false,
    List<String>? ran,
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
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
            onSeek: (_) {},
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
