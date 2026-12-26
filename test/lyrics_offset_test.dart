import 'dart:async';

import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_management.dart';
import 'package:echo_mobile/features/lyrics/lyrics_offset.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('app.echo.platform/library');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<int> writes;
  late bool fail;
  late Duration? position;
  final changes = ValueNotifier(0);
  Completer<void>? pending;

  setUp(() {
    writes = [];
    fail = false;
    pending = null;
    position = const Duration(milliseconds: 1250);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hasPreviousLyrics') return false;
      if (call.method == 'echoLinkLocalSync') return '{"offsetMs":0}';
      if (call.method == 'setLyricsOffset') {
        expect(call.arguments['trackId'], 'original');
        writes.add(call.arguments['offsetMs'] as int);
        if (fail) throw PlatformException(code: 'writeFailed');
        await pending?.future;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> open(WidgetTester t, void Function(bool) done) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => done(
                await manageTrackLyrics(
                  context,
                  trackId: 'original',
                  title: 'Song',
                  artist: 'Artist',
                  current: const [
                    LyricLine(Duration.zero, '第一句'),
                    LyricLine(Duration(seconds: 1), '第二句'),
                  ],
                  position: () => position,
                  trackChanges: changes,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  testWidgets('连续点五次立即预览半秒，退出时等待末次写入并刷新', (t) async {
    bool? changed;
    await open(t, (result) => changed = result);
    expect(find.text('第二句'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await t.tap(find.text('延后'));
      await t.pump(const Duration(milliseconds: 30));
    }
    expect(find.text('+500 ms'), findsOneWidget);
    expect(find.text('第一句'), findsOneWidget);
    expect(writes, isEmpty);
    pending = Completer<void>();
    await t.binding.handlePopRoute();
    await t.pump();
    expect(changed, isNull);
    expect(writes, [500]);
    pending!.complete();
    await t.pumpAndSettle();
    expect(changed, isTrue);
  });

  for (final held in [false, true]) {
    testWidgets('第二指介入${held ? "长按中" : "识别前"}，歌词偏移不再累加', (t) async {
      await open(t, (_) {});
      final hold = await t.startGesture(t.getCenter(find.text('延后')));
      if (held) await t.pump(const Duration(milliseconds: 530));
      final other = await t.startGesture(t.getCenter(find.text('第二句')));
      await other.up();
      await t.pump(const Duration(milliseconds: 850));
      await hold.up();
      await t.pump(const Duration(milliseconds: 350));
      expect(writes, held ? [100] : isEmpty);
      await t.tap(find.text('延后'));
      await t.pump(const Duration(milliseconds: 350));
      expect(writes.last, held ? 200 : 100);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    });
  }

  testWidgets('长按持续调整，松开停止，重置并避免操作已切换的歌', (t) async {
    bool? changed;
    await open(t, (result) => changed = result);
    final hold = await t.startGesture(t.getCenter(find.text('提前')));
    await t.pump(const Duration(milliseconds: 610));
    await t.pump(const Duration(milliseconds: 420));
    await hold.up();
    await t.pump(const Duration(milliseconds: 350));
    expect(writes.single, lessThanOrEqualTo(-300));
    await t.pump(const Duration(seconds: 1));
    expect(writes, hasLength(1));
    await t.tap(find.byTooltip('重置').first);
    await t.pump(const Duration(milliseconds: 300));
    expect(writes.last, 0);
    position = null;
    changes.value++;
    await t.pump();
    expect(find.text('已切歌，请重新打开歌词管理'), findsOneWidget);
    await t.tap(find.text('延后'));
    await t.pump(const Duration(milliseconds: 350));
    expect(writes, hasLength(2));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(changed, isFalse);
  });

  testWidgets('偏移写入失败保留目标，可就地重试', (t) async {
    fail = true;
    await open(t, (_) {});
    await t.tap(find.text('延后'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.text('歌词偏移未保存'), findsOneWidget);
    expect(find.text('+100 ms'), findsWidgets);
    fail = false;
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(writes, [100, 100]);
    expect(find.text('歌词偏移未保存'), findsNothing);
    expect(find.text('提前'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  });

  testWidgets('慢写入串行合并，关闭时不遗漏最终偏移且限制在正负三十秒', (t) async {
    final session = TrackLyricsOffset('original')..load(0);
    pending = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      writes.add(call.arguments['offsetMs'] as int);
      await pending!.future;
      return null;
    });
    session.adjust(50000, () => throw StateError('save'));
    await t.pump(const Duration(milliseconds: 250));
    expect(writes, [30000]);
    session.adjust(150, () {});
    session.adjust(-50000, () {});
    final flushed = session.flush(close: true);
    pending!.complete();
    await t.pump();
    expect(await flushed, isTrue);
    expect(writes, [30000, -30000]);
  });
}
