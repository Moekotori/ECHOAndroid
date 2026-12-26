import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/player/native_queue_list.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/queue_row.dart';
import 'package:echo_mobile/features/player/queue_sheet.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const play = MethodChannel('app.echo.platform/playback');
  const events = EventChannel('app.echo.platform/playback/state');
  final sheet = find.byType(NativeQueueList);
  final search = find.byType(EditableText);
  Finder row(String name) => find.widgetWithText(QueueRow, name);

  Future<List<MethodCall>> open(
    WidgetTester t, {
    int more = 0,
    bool duplicates = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    final m = t.binding.defaultBinaryMessenger;
    final edits = <MethodCall>[];
    final tracks = [
      'Alpha',
      'Beta',
      'Gamma',
      if (duplicates) ...['Beta reprise', 'Alpha'],
      for (var i = 0; i < more; i++) 'Song $i',
    ];
    final shuffleOrder = duplicates ? [0, 3, 1, 4, 2] : null;
    m.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, s) {
          s.success({
            'trackId': 'Alpha',
            'title': 'Alpha',
            'queueRevision': 4,
            'queueIndex': 0,
            'repeat': 'all',
            if (shuffleOrder != null) ...{
              'shuffle': true,
              'shuffledNextIndex': shuffleOrder[1],
              'shuffledNext': {
                'id': tracks[shuffleOrder[1]],
                'durationMs': 210000,
              },
            },
            'playing': false,
            'buffering': false,
            'positionMs': 0,
            'durationMs': 210000,
            'speed': 1.0,
            'hasNext': true,
            'hasPrevious': false,
            'exclusive': false,
            'output': 'system',
          });
        },
      ),
    );
    m.setMockMethodCallHandler(play, (call) async {
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 4,
          'shuffleOrder': ?shuffleOrder,
          'items': [
            for (final title in tracks)
              {
                'id': title,
                'title': title,
                'durationMs': 210000,
                'artist': 'Artist',
              },
          ],
        };
      }
      if (call.method == 'editQueue') edits.add(call);
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final settings = SettingsController();
    addTearDown(() {
      t.view.reset();
      player.dispose();
      settings.dispose();
      m.setMockStreamHandler(events, null);
      m.setMockMethodCallHandler(play, null);
    });
    await t.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            theme: echoTheme(Brightness.light),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showQueue(context, player),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(row('Beta'), findsOneWidget);
    return edits;
  }

  Future<TestGesture> move(WidgetTester t, String name, Offset delta) async {
    final box = t.getRect(row(name));
    final g = await t.startGesture(Offset(box.right - 80, box.center.dy));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(delta / 10);
      await t.pump(const Duration(milliseconds: 32));
    }
    await t.pump(const Duration(milliseconds: 150));
    return g;
  }

  testWidgets('按搜索结果或整个队列加入歌单，保留重复位置，无结果不显示空操作', (t) async {
    final edits = await open(t, duplicates: true);
    const library = MethodChannel('app.echo.platform/library');
    final messenger = t.binding.defaultBinaryMessenger;
    final saved = <List<Object?>>[];
    messenger.setMockMethodCallHandler(library, (call) async {
      switch (call.method) {
        case 'playlistQueueTracks':
          return call.arguments['trackIds'];
        case 'playlistTargets':
          return [
            {'id': 'p', 'title': '通勤', 'count': 1, 'contains': 0},
          ];
        case 'collection':
          return {'total': 0, 'entries': []};
        case 'isFavorite':
          return false;
        case 'collectionChange':
          expect(call.arguments['action'], 'saveQueue');
          saved.add(call.arguments['trackIds'] as List<Object?>);
          return {'added': saved.last.length, 'skipped': 0};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(library, null));
    Future<void> menu(String term) async {
      await t.enterText(search, term);
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('更多操作').last);
      await t.pumpAndSettle();
    }

    for (final filtered in [true, false]) {
      await menu('Alpha');
      final subset = find.text('搜索结果加入歌单（2 首）');
      final all = find.text('整个队列加入歌单（5 首）');
      expect(subset, findsOneWidget);
      expect(all, findsOneWidget);
      await t.tap(filtered ? subset : all);
      await t.pumpAndSettle();
      await t.tap(find.text('通勤'));
      await t.pumpAndSettle();
    }
    await menu('Beta');
    await t.tap(find.text('搜索结果加入歌单（2 首）'));
    await t.pumpAndSettle();
    await t.tap(find.text('通勤'));
    await t.pumpAndSettle();
    expect(saved, [
      ['Alpha', 'Alpha'],
      ['Alpha', 'Beta', 'Gamma', 'Beta reprise', 'Alpha'],
      ['Beta reprise', 'Beta'],
    ]);
    await menu('nothing matches');
    expect(find.textContaining('搜索结果加入'), findsNothing);
    expect(find.text('整个队列加入歌单（5 首）'), findsOneWidget);
    expect(edits, isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  });

  testWidgets('左滑已过删除阈值时第二指按住同一行，不误移除', (t) async {
    final edits = await open(t);
    final swipe = await move(t, 'Beta', const Offset(-240, 0));
    final rect = t.getRect(row('Beta'));
    final second = await t.startGesture(
      Offset(rect.right - 32, rect.center.dy),
    );
    await second.up();
    await swipe.up();
    await t.pumpAndSettle();
    expect(edits, isEmpty);
    expect(row('Beta').hitTestable(), findsOneWidget);
  });

  testWidgets('下拉过半程再按第二指，不关闭队列', (t) async {
    await open(t);
    final first = await move(t, 'Alpha', const Offset(0, 170));
    final second = await t.startGesture(t.getCenter(row('Alpha')));
    await second.up();
    await first.up();
    await t.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(row('Alpha').hitTestable(), findsOneWidget);
  });

  testWidgets('取消左滑不会移除，取消下拉不会关闭队列，正常下拉仍能关闭', (t) async {
    final edits = await open(t);
    final swipe = await move(t, 'Beta', const Offset(-240, 0));
    await swipe.cancel();
    await t.pumpAndSettle();
    expect(edits, isEmpty);
    expect(row('Beta').hitTestable(), findsOneWidget);
    final pull = await move(t, 'Alpha', const Offset(0, 170));
    await pull.cancel();
    await t.pumpAndSettle();
    expect(sheet, findsOneWidget);
    final close = await move(t, 'Alpha', const Offset(0, 170));
    await close.up();
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
  });
  testWidgets('队列标题区域大幅下拉后取消，长队列仍可操作', (t) async {
    await open(t, more: 12);
    final title = t.getTopLeft(sheet) + const Offset(95, -25);
    final finger = await t.startGesture(title);
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 32));
      await t.pump(const Duration(milliseconds: 25));
    }
    await finger.cancel();
    await t.pumpAndSettle();
    expect(sheet, findsOneWidget);
    final pull = await move(t, 'Alpha', const Offset(0, 175));
    await pull.cancel();
    await t.pumpAndSettle();
    expect(row('Alpha').hitTestable(), findsOneWidget);
    await t.dragFrom(title, const Offset(0, 205));
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('队列行收起时变更搜索，移除仍提交一次并恢复点歌', (t) async {
    final edits = await open(t);
    await t.enterText(search, 'Beta');
    await t.pumpAndSettle();
    final swipe = await move(t, 'Beta', const Offset(-240, 0));
    await swipe.up();
    await t.pump();
    // 等左滑动画结束，确认已进入行收起阶段再替换搜索结果。
    for (
      var i = 0;
      i < 20 && t.widget<QueueRow>(row('Beta')).onTap != null;
      i++
    ) {
      await t.pump(const Duration(milliseconds: 15));
    }
    expect(t.widget<QueueRow>(row('Beta')).onTap, isNull);
    expect(edits, isEmpty);
    await t.enterText(search, 'Gamma');
    await t.pumpAndSettle();
    expect(edits.single.arguments, {
      'action': 'remove',
      'revision': 4,
      'index': 1,
    });
    await t.tap(row('Gamma'));
    await t.pumpAndSettle();
    expect(edits.last.arguments, {'action': 'play', 'revision': 4, 'index': 2});
    expect(edits, hasLength(2));
  });
  testWidgets('软键盘上方能点到队列唯一结果，横竖屏无结果也能继续搜索', (t) async {
    await open(t);
    for (final (size, ime) in [
      (const Size(320, 660), 286.0),
      (const Size(390, 844), 340.0),
      (const Size(780, 360), 182.0),
    ]) {
      t.view.physicalSize = size;
      t.view.viewInsets = FakeViewPadding(bottom: ime);
      await t.pumpAndSettle();
      await t.enterText(search, 'none');
      await t.pumpAndSettle();
      expect(row('Gamma'), findsNothing);
      await t.enterText(search, 'Gamma');
      await t.pumpAndSettle();
      expect(row('Gamma').hitTestable(), findsOneWidget);
      expect(
        t.getRect(row('Gamma')).bottom,
        lessThanOrEqualTo(size.height - ime),
      );
      expect(t.takeException(), isNull);
    }
  });
}
