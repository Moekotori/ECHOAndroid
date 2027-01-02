import 'dart:async';

import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/cover_byte_cache.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('慢速本地封面只启动两路，滑走的行撤销排队，共享读者保留请求', (tester) async {
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    final release = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'artwork');
      calls.add(call.arguments['id'] as String);
      await release.future;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      CoverImage.clearCachedBytes();
    });
    Widget rows(List<int> ids, {bool enabled = true}) => Directionality(
      textDirection: TextDirection.ltr,
      child: TickerMode(
        enabled: enabled,
        child: Stack(
          children: [
            for (final id in ids)
              SizedBox.square(
                dimension: 40,
                child: CoverImage(CoverArt(id, localTrackId: 'slow$id')),
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      rows([0, 1, 2, 2, for (var i = 3; i < 100; i++) i]),
    );
    expect(calls, ['slow0', 'slow1']);
    await tester.pumpWidget(rows([2, 100]));
    expect(calls, hasLength(2));
    release.complete();
    await tester.pump();
    expect(calls, ['slow0', 'slow1', 'slow2', 'slow100']);
    await tester.pumpWidget(rows([101], enabled: false));
    expect(calls, hasLength(4));
    await tester.pumpWidget(rows([101]));
    expect(calls.last, 'slow101');
  });

  testWidgets('显式预载保留排队请求，最后一个行读者离开才取消', (tester) async {
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    final gate = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.arguments['id'] as String);
      await gate.future;
      return Uint8List.fromList([7]);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final cache = CoverByteCache();
    for (final id in ['first', 'second']) {
      cache.acquire(id, 128, forView: true);
    }
    final shared = cache.acquire('shared', 128, forView: true);
    expect(cache.acquire('shared', 128, forView: true), same(shared));
    cache.release(shared);
    expect(cache.contains(('shared', 128)), isTrue);
    final pinned = cache.acquire('preload', 128, forView: true);
    expect(cache.acquire('preload', 128), same(pinned));
    cache.release(pinned);
    cache.release(shared);
    expect(cache.contains(('shared', 128)), isFalse);
    expect(await shared.future, isNull);
    gate.complete();
    await tester.pump();
    expect(await pinned.future, [7]);
    expect(calls, ['first', 'second', 'preload']);
  });

  test('封面字节按缓存容量和底层大小淘汰，内存压力后释放已完成的项', () async {
    final cache = CoverByteCache();
    final loaders = List.generate(
      3,
      (_) =>
          (int size) async => Uint8List(3 << 20),
    );
    for (final load in loaders) {
      await cache.acquire(load, 128).future;
    }
    expect(cache.contains((loaders[0], 128)), isFalse);
    expect(cache.contains((loaders[1], 128)), isTrue);
    expect(cache.contains((loaders[2], 128)), isTrue);
    Future<Uint8List> large(int size) async =>
        Uint8List.view(Uint8List(9 << 20).buffer, 0, 8);
    expect(await cache.acquire(large, 128).future, hasLength(8));
    expect(cache.contains((large, 128)), isFalse);
    cache.clearCompleted();
    expect(cache.contains((loaders.last, 128)), isFalse);
  });
}
