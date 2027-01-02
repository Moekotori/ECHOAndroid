import 'dart:async';
import 'dart:math' as math;

import 'package:echo_mobile/features/player/metro_route.dart';
import 'package:echo_mobile/features/player/native_queue_list.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/queue_row.dart';
import 'package:echo_mobile/features/player/queue_window.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _methods = MethodChannel('app.echo.platform/playback');
const _events = EventChannel('app.echo.platform/playback/state');

class _Queue {
  _Queue(this.size, int current) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          _sink = listener;
          select(current);
        },
      ),
    );
    messenger.setMockMethodCallHandler(_methods, (call) async {
      if (call.method == 'editQueue') edits.add(call.arguments as Map);
      if (call.method != 'queueSnapshot') return null;
      final args = call.arguments as Map;
      reads.add(args);
      if (args['window'] != true && searchGate != null) {
        await searchGate!.future;
      }
      final limit = args['limit'] as int;
      final offset = args['offset'] as int;
      final start = args['window'] == true && args['expectedRevision'] == null
          ? math.min(offset, math.max(0, size - limit))
          : offset;
      return {
        'revision': revision,
        'total': size,
        'offset': start,
        if (args['includeNextUp'] == true) 'nextUpIndices': pending,
        'items': [
          for (var i = start; i < size && i < start + limit; i++)
            {
              'id': 'id${i % 5}',
              'entryId': 'entry$i',
              'title': 'song $i',
              'durationMs': 60000,
              'nextUp': pending.contains(i),
            },
        ],
      };
    });
    player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(_events, null);
      messenger.setMockMethodCallHandler(_methods, null);
    });
  }

  final int size;
  int revision = 1;
  Completer<void>? searchGate;
  final pending = <int>[];
  late final PlayerController player;
  late MockStreamHandlerEventSink _sink;
  final reads = <Map>[];
  final edits = <Map>[];

  ScrollPosition scroll(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      )
      .position;

  void select(int index, {String repeat = 'all'}) => _sink.success({
    'trackId': 'id${index % 5}',
    'title': 'song $index',
    'queueIndex': index,
    'queueRevision': revision,
    'playing': false,
    'repeat': repeat,
    'buffering': false,
    'positionMs': 0,
    'durationMs': 60000,
    'speed': 1.0,
    'hasNext': true,
    'hasPrevious': true,
    'exclusive': false,
    'output': 'system',
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NativeQueueList(player: player)),
      ),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('万首队列打开和跨页跳转只构建视口附近的行，点播保留原下标', (tester) async {
    final queue = _Queue(10000, 9984);
    var builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, built) {
      if (element.widget is QueueRow) builds++;
      previous?.call(element, built);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    await queue.open(tester);
    expect(queue.reads.single['limit'], 128);
    expect(queue.reads.single['includeNextUp'], isTrue);
    expect(builds, inInclusiveRange(1, 60));
    expect(find.text('song 9984').hitTestable(), findsOneWidget);
    final scroll = queue.scroll(tester);
    builds = 0;
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(queue.reads, hasLength(2));
    expect(queue.reads.last['expectedRevision'], 1);
    expect(builds, inInclusiveRange(1, 60));
    expect(find.text('song 0').hitTestable(), findsOneWidget);
    scroll.jumpTo(5000 * QueueRow.height);
    await tester.pumpAndSettle();
    expect(queue.reads, hasLength(3));
    await tester.tap(find.text('song 5001'));
    await tester.pumpAndSettle();
    expect(queue.reads, hasLength(3));
    expect(queue.edits.single, {
      'action': 'play',
      'index': 5001,
      'revision': 1,
    });
  });

  testWidgets('拖动深处的曲目按原队列位置提交一次，手柄仍能跨行', (tester) async {
    final queue = _Queue(10000, 8000);
    await queue.open(tester);
    final handle = find.byWidgetPredicate(
      (w) => w is ReorderableDragStartListener && w.index == 8001,
    );
    // Move through both drop targets so Flutter can animate the gap.
    await tester.timedDrag(
      handle,
      const Offset(0, QueueRow.height * 2),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(queue.edits.single, {
      'action': 'move',
      'index': 8001,
      'destination': 8003,
      'revision': 1,
    });
  });

  testWidgets('搜索清空时立即放弃后续批次，已加载的当前项仍可见', (tester) async {
    final queue = _Queue(10000, 8000)..searchGate = Completer<void>();
    await queue.open(tester);
    await tester.enterText(find.byType(EditableText), 'song');
    await tester.enterText(find.byType(EditableText), 'song 3');
    expect(queue.reads, hasLength(2));
    await tester.enterText(find.byType(EditableText), '');
    queue.searchGate!.complete();
    await tester.pumpAndSettle();
    expect(queue.reads, hasLength(2));
    expect(find.text('song 8000').hitTestable(), findsOneWidget);
  });

  testWidgets('搜索读取所有页，未加载的下一首播放仍限制拖动', (tester) async {
    final queue = _Queue(650, 580)..pending.add(4);
    await queue.open(tester);
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    await tester.enterText(find.byType(EditableText), '14');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '145x');
    await tester.pumpAndSettle();
    expect(find.text('song 145'), findsNothing);
    await tester.enterText(find.byType(EditableText), '145');
    await tester.pumpAndSettle();
    expect(queue.reads.skip(1).map((r) => r['offset']), [0, 200, 400, 600]);
    expect(find.text('song 145').hitTestable(), findsOneWidget);
    await tester.tap(find.text('song 145'));
    await tester.pumpAndSettle();
    expect(queue.edits.single['index'], 145);
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    // The full search result has been released. A distant jump reads only
    // one replacement window and still respects the earlier manual entry.
    queue.scroll(tester).jumpTo(350 * QueueRow.height);
    await tester.pumpAndSettle();
    expect(queue.reads, hasLength(6));
    expect(queue.reads.last['limit'], 128);
    expect(find.text('song 350').hitTestable(), findsOneWidget);
    expect(find.byType(ReorderableDragStartListener), findsNothing);
  });

  testWidgets('缓存最多保留四页，同一位置的旧版本响应不能拼进新队列', (tester) async {
    final queue = _Queue(10000, 0);
    final window = QueueWindow(await QueueWindow.firstPage(0));
    for (final i in [1000, 2000, 3000, 4000]) {
      await window.read(i);
      expect(window[i]?.entryId, 'entry$i');
    }
    expect(window[0], isNull);
    queue.revision++;
    await expectLater(window.read(0), throwsA(isA<PlatformException>()));
    expect(window[0], isNull);
  });

  testWidgets('地铁环线跨尾只读附近和首站，切到顺序播放只补终点', (tester) async {
    final queue = _Queue(10000, 9998);
    await tester.pump();
    final source = MetroRouteSource(queue.player);
    addTearDown(source.dispose);
    await tester.pump();
    expect(source.trip?.ahead.map((s) => s.index), [9999, 0, 1, 2, 3, 4, 5, 6]);
    expect(queue.reads.map((r) => r['limit']), [32, 8]);
    queue.select(9999);
    await tester.pump();
    expect(queue.reads, hasLength(2));
    expect(source.trip?.next?.index, 0);
    queue.select(3000, repeat: 'off');
    await tester.pump();
    expect(source.trip?.terminus?.index, 9999);
    expect(queue.reads.map((r) => r['limit']), [32, 8, 32, 1]);
    expect(await source.transfer(source.trip!.terminus!), isTrue);
    expect(queue.edits.single['index'], 9999);
  });
}
