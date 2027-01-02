import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _showLyrics(WidgetTester tester, LyricsClock clock) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LyricsView(
          lines: clock.lines,
          clock: clock,
          style: const AuroraLyrics(),
          surface: const LyricsSurface(
            ink: Colors.white,
            dim: Colors.grey,
            accent: Colors.pink,
          ),
          fontSize: 18,
          showPronunciation: true,
          onSeek: (_) {},
        ),
      ),
    ),
  );
}

/// 60 Hz 定时视觉时钟按 16 ms 周期调度帧；确认当前已预约帧或在 20 ms 内推进逐字进度。
Future<bool> _schedulesFrame(
  WidgetTester tester,
  void Function(Duration step) advance,
) async {
  if (tester.binding.hasScheduledFrame) return true;
  final before = {
    for (final text in tester.widgetList<LyricText>(find.byType(LyricText)))
      if (text.line.sweep != null) text.line.text: text.line.sweep!.value,
  };
  if (before.isEmpty) return false;
  const step = Duration(milliseconds: 20);
  advance(step);
  await tester.pump(step);
  final after = {
    for (final text in tester.widgetList<LyricText>(find.byType(LyricText)))
      if (text.line.sweep != null) text.line.text: text.line.sweep!.value,
  };
  return before.entries.any((e) => after[e.key] != e.value);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('长歌词连续跨段跳转再回到开头，原文和注音仍能逐字更新', (tester) async {
    final lines = List.generate(900, (i) {
      final start = Duration(seconds: i * 2);
      final end = start + const Duration(seconds: 2);
      return LyricLine(
        start,
        'row $i',
        words: [LyricWord(start, 'row $i', end: end)],
        romanization: 'read $i',
        romanizationWords: [LyricWord(start, 'read $i', end: end)],
      );
    });
    var now = Duration.zero;
    final clock = LyricsClock(lines: lines, position: () => now)..active = true;
    addTearDown(clock.dispose);
    await _showLyrics(tester, clock);
    for (var i = 1; i < 80; i++) {
      now = Duration(seconds: i * 20);
      clock.sync();
      if (i % 10 == 0) await tester.pump();
    }
    now = const Duration(milliseconds: 500);
    clock.sync();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final sweeps = {
      for (final text in tester.widgetList<LyricText>(find.byType(LyricText)))
        if (text.line.sweep != null) text.line.text: text.line.sweep!,
    };
    expect(sweeps.keys, unorderedEquals(['row 0', 'read 0']));
    expect(sweeps['row 0']!.value, 1.25);
    expect(sweeps['read 0']!.value, 1.5);
    now = const Duration(seconds: 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(sweeps['row 0']!.value, 2.5);
    expect(sweeps['read 0']!.value, 3);
    expect(await _schedulesFrame(tester, (dt) => now += dt), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('手动翻看期间当前歌词离屏停帧，恢复跟随时继续逐字绘制', (tester) async {
    final lines = [
      const LyricLine(
        Duration.zero,
        'active',
        words: [LyricWord(Duration.zero, 'active', end: Duration(seconds: 40))],
      ),
      for (var i = 1; i <= 100; i++)
        LyricLine(Duration(seconds: 40 + i), 'row $i'),
    ];
    var now = const Duration(seconds: 4);
    final clock = LyricsClock(lines: lines, position: () => now)..active = true;
    addTearDown(clock.dispose);
    await _showLyrics(tester, clock);
    await tester.pump(const Duration(seconds: 1));
    expect(await _schedulesFrame(tester, (dt) => now += dt), isTrue);
    final drag = await tester.startGesture(const Offset(240, 410));
    await drag.moveBy(const Offset(0, -40));
    await tester.pump();
    await drag.moveBy(const Offset(0, -1300));
    await tester.pump(const Duration(milliseconds: 200));
    await drag.moveBy(const Offset(0, -1));
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.bySemanticsLabel('active'), findsNothing);
    var frames = 0;
    for (var i = 0; i < 120; i++) {
      const dt = Duration(microseconds: 8333);
      now += dt;
      if (tester.binding.hasScheduledFrame) frames++;
      await tester.pump(dt);
    }
    expect(frames, 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel('active'), findsOneWidget);
    expect(await _schedulesFrame(tester, (dt) => now += dt), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('同一句内的停顿不连续渲染，注音与原文先后恢复，回退仍校准', (tester) async {
    const lines = [
      LyricLine(
        Duration.zero,
        '日月',
        words: [
          LyricWord(Duration.zero, '日', end: Duration(seconds: 1)),
          LyricWord(Duration(seconds: 8), '月', end: Duration(seconds: 9)),
        ],
        romanization: 'ab',
        romanizationWords: [
          LyricWord(Duration.zero, 'a', end: Duration(seconds: 2)),
          LyricWord(Duration(seconds: 6), 'b', end: Duration(seconds: 7)),
        ],
      ),
      LyricLine(Duration(seconds: 15), '下一句'),
    ];
    var now = Duration.zero;
    final clock = LyricsClock(lines: lines, position: () => now)..active = true;
    await _showLyrics(tester, clock);
    now = const Duration(seconds: 3);
    await tester.pump(now);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    for (var tick = 0; tick < 120; tick++) {
      const interval = Duration(microseconds: 8333);
      now += interval;
      await tester.pump(interval);
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
    now = const Duration(milliseconds: 6100);
    await tester.pump(const Duration(seconds: 2));
    expect(await _schedulesFrame(tester, (dt) => now += dt), isTrue);
    now = const Duration(milliseconds: 7300);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    now = const Duration(milliseconds: 8300);
    clock.sync();
    expect(tester.binding.hasScheduledFrame, isTrue);
    now = const Duration(seconds: 4);
    await tester.pump();
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    now = const Duration(milliseconds: 300);
    clock.sync();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(const SizedBox());
    clock.dispose();
  });

  testWidgets('间奏停帧，注音唱完才停，同一句回退后恢复', (tester) async {
    const lines = [
      LyricLine(
        Duration.zero,
        '光',
        words: [LyricWord(Duration.zero, '光', end: Duration(seconds: 1))],
        romanization: 'hikari',
        romanizationWords: [
          LyricWord(Duration.zero, 'hikari', end: Duration(seconds: 2)),
        ],
      ),
      LyricLine(Duration(seconds: 30), '下一句'),
    ];
    var now = Duration.zero;
    final clock = LyricsClock(lines: lines, position: () => now)..active = true;
    await _showLyrics(tester, clock);
    now = const Duration(milliseconds: 1500);
    await tester.pump(now);
    expect(await _schedulesFrame(tester, (dt) => now += dt), isTrue);
    now = const Duration(seconds: 5);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    now = const Duration(milliseconds: 500);
    clock.sync();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(const SizedBox());
    clock.dispose();
  });

  test('缩略图复用在途请求，释放最后一个读者才撤销排队，优先新行', () async {
    final gate = Completer<void>();
    final seen = <String>[];
    final session = CompanionSession(
      LinkTarget.parse('http://127.0.0.1:3000'),
      client: MockClient((request) async {
        seen.add(request.url.queryParameters['id']!);
        await gate.future;
        return http.Response(
          '{"image":{"mime":"image/jpeg","bytes":"AQ=="}}',
          200,
        );
      }),
    );
    addTearDown(session.close);
    final catalog = session.catalog;
    final reads = [for (var i = 0; i < 100; i++) catalog.thumbnail('c$i')];
    expect(identical(catalog.thumbnail('c0'), reads.first), isTrue);
    final release = Completer<void>();
    final stale = catalog.thumbnail('stale', abort: release.future);
    final shared = catalog.thumbnail('shared', abort: release.future);
    expect(identical(shared, catalog.thumbnail('shared')), isTrue);
    release.complete();
    await Future<void>.delayed(Duration.zero);
    expect(seen, hasLength(2));
    gate.complete();
    expect(await stale, isNull);
    expect((await shared)?.bytes, [1]);
    await Future.wait(reads);
    expect(seen.take(4), ['c0', 'c1', 'shared', 'c99']);
    expect(seen, hasLength(101));
    expect(seen, isNot(contains('stale')));
  });

  test('队列分批读取保留重复曲目和顺序，版本变化时拒绝拼接', () async {
    const channel = MethodChannel('app.echo.platform/playback');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final offsets = <int>[];
    var changed = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final offset = args['offset'] as int;
      final limit = args['limit'] as int;
      offsets.add(offset);
      if (offset != 0) expect(args['expectedRevision'], 5);
      return {
        'revision': changed && offset > 0 ? 6 : 5,
        'offset': offset,
        'total': 407,
        if (offset == 0) 'shuffleOrder': List.generate(407, (i) => 406 - i),
        if (args['knownRevision'] != 5)
          'items': [
            for (var i = offset; i < offset + limit && i < 407; i++)
              {'id': 'song', 'entryId': 'id$i', 'durationMs': 3000},
          ],
      };
    });
    const queue = LocalPlaybackQueue();
    final first = await queue.snapshot();
    expect(offsets, [0, 200, 400]);
    expect(first.tracks.last.entryId, 'id406');
    expect(first.shuffleOrder!.first, 406);
    final reused = await queue.snapshot(reuse: first);
    expect(identical(first.tracks, reused.tracks), isTrue);
    expect(offsets.last, 0);
    changed = true;
    await expectLater(queue.snapshot(), throwsA(isA<PlatformException>()));
    expect(offsets.last, 200);
    offsets.clear();
    await expectLater(
      queue.snapshot(isCurrent: () => false),
      throwsA(isA<PlatformException>()),
    );
    expect(offsets, [0]);
  });
}
