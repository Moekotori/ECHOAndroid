import 'package:echo_mobile/design/press_highlight.dart';
import 'package:echo_mobile/features/player/native_queue_list.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/queue_row.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('playback buttons cycle through smart radio and ordinary modes', (
    tester,
  ) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    Future<void> advanceFrame() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late MockStreamHandlerEventSink sink;
    const state = {
      'trackId': 'seed',
      'title': 'Seed',
      'queueRevision': 12,
      'queueIndex': 0,
      'repeat': 'all',
      'smartRadioSupported': true,
      'playing': false,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 2000,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    };
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          sink.success(state);
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'setPlayMode') {
        sink.success({
          ...state,
          ...(call.arguments as Map).cast<String, Object?>(),
          'smartRadioStrategy': 'night',
          if (call.arguments['shuffle'] == true)
            'shuffledNext': {
              'id': 'other',
              'title': 'Real next',
              'durationMs': 3000,
            },
        });
      }
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 12,
          'items': [
            {'id': 'seed', 'title': 'Seed', 'durationMs': 2000},
            {
              'id': 'pick',
              'entryId': 'radio-occurrence',
              'title': 'Pick',
              'durationMs': 2000,
              'smartRadioReasons': ['composer'],
            },
          ],
        };
      }
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final options = PlayerOptions(
      player: player,
      targets: const [CastTarget.local],
    );
    final settings = SettingsController();
    addTearDown(() {
      options.dispose();
      settings.dispose();
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationDelegates,
        home: SettingsScope(
          settings: settings,
          child: PlayerScope(
            player: player,
            child: PlayerPage(
              config: PlayerPageConfig(
                options: options,
                lyrics: (_) async => [],
                onOpenLink: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await advanceFrame();
    final l10n = tester.element(find.byType(PlayerPage)).l10n;
    Finder modeButton(PlayMode mode) => find.bySemanticsLabel(
      l10n.playModeSemantics(mode.localizedLabel(l10n)),
    );
    Finder modeChip(PlayMode mode) =>
        find.widgetWithText(PressHighlight, mode.localizedLabel(l10n));
    for (final next in [
      PlayMode.smartRadio,
      PlayMode.sequential,
      PlayMode.shuffle,
      PlayMode.loopOne,
      PlayMode.loopAll,
    ]) {
      await tester.tap(modeButton(player.playMode));
      await advanceFrame();
      expect(player.playMode, next);
      expect(modeButton(next), findsOneWidget);
      expect(player.nativeState.queueRevision, 12);
    }
    expect(
      calls
          .where((call) => call.method == 'setPlayMode')
          .map((call) => call.arguments),
      [
        {'repeat': 'off', 'shuffle': false, 'smartRadio': true},
        {'repeat': 'off', 'shuffle': false},
        {'repeat': 'all', 'shuffle': true},
        {'repeat': 'one', 'shuffle': false},
        {'repeat': 'all', 'shuffle': false},
      ],
    );

    await tester.longPress(modeButton(PlayMode.loopAll));
    await advanceFrame();
    final menuOrder = [
      PlayMode.sequential,
      PlayMode.shuffle,
      PlayMode.loopOne,
      PlayMode.loopAll,
      PlayMode.smartRadio,
    ];
    final rowPositions = menuOrder
        .map((mode) => tester.getTopLeft(modeChip(mode)).dy)
        .toList();
    expect(rowPositions, orderedEquals([...rowPositions]..sort()));
    await tester.tap(find.text(PlayMode.loopOne.localizedLabel(l10n)));
    await advanceFrame();
    expect(player.playMode, PlayMode.loopOne);

    await tester.tap(find.bySemanticsLabel(l10n.playQueue));
    await advanceFrame();
    for (final next in [PlayMode.loopAll, PlayMode.smartRadio]) {
      await tester.tap(modeChip(player.playMode));
      await advanceFrame();
      expect(player.playMode, next);
    }
    expect(find.text('Night'), findsOneWidget);
    expect(find.text('Same composer'), findsOneWidget);
    await tester.tap(find.byTooltip('Pick another track'));
    await advanceFrame();
    expect(
      calls
          .singleWhere((call) => call.method == 'smartRadioFeedback')
          .arguments,
      {
        'index': 1,
        'revision': 12,
        'entryId': 'radio-occurrence',
        'keep': false,
      },
    );
    await tester.longPress(modeChip(PlayMode.smartRadio));
    await advanceFrame();
    await tester.tap(find.text(PlayMode.sequential.localizedLabel(l10n)).last);
    await advanceFrame();
    expect(player.playMode, PlayMode.sequential);
    await tester.tap(modeChip(PlayMode.sequential));
    await advanceFrame();
    expect(find.textContaining('Real next'), findsOneWidget);
    expect(find.text(l10n.upNext), findsNothing);
    expect(player.previewTitle(forward: true), 'Real next');
  });

  testWidgets('随机顺序跟随原生下一首，重复曲目按原队列下标点播和移除', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    final edits = <MethodCall>[];
    late MockStreamHandlerEventSink sink;
    const base = {
      'trackId': 'a',
      'queueRevision': 7,
      'queueIndex': 1,
      'repeat': 'all',
      'playing': false,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 1000,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': true,
      'exclusive': false,
      'output': 'system',
    };
    var order = [0, 2, 1];
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          sink.success(base);
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 7,
          'shuffleOrder': order,
          'items': [
            {'id': 'a', 'title': 'First A', 'durationMs': 1000},
            {'id': 'a', 'title': 'Second A', 'durationMs': 1000},
            {'id': 'b', 'title': 'Third B', 'durationMs': 1000},
          ],
        };
      }
      if (call.method == 'editQueue') edits.add(call);
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NativeQueueList(player: player)),
      ),
    );
    await tester.pumpAndSettle();
    List<String> titles() => tester
        .widgetList<QueueRow>(find.byType(QueueRow))
        .map((row) => row.title)
        .toList();
    expect(titles(), ['First A', 'Second A', 'Third B']);
    void shuffle(int next, String id) => sink.success({
      ...base,
      'shuffle': true,
      'shuffledNextIndex': next,
      'shuffledNext': {'id': id, 'durationMs': 1000},
    });
    shuffle(0, 'a');
    await tester.pumpAndSettle();
    expect(titles(), ['Second A', 'First A', 'Third B']);
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    await tester.tap(find.text('First A'));
    await tester.pumpAndSettle();
    expect(edits.single.arguments, {
      'action': 'play',
      'revision': 7,
      'index': 0,
    });
    order = [1, 2, 0];
    shuffle(2, 'b');
    await tester.pumpAndSettle();
    expect(titles(), ['Second A', 'Third B', 'First A']);
    await tester.drag(find.text('Third B'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(edits.last.arguments, {
      'action': 'remove',
      'revision': 7,
      'index': 2,
    });
    sink.success(base);
    await tester.pumpAndSettle();
    expect(titles(), ['First A', 'Second A', 'Third B']);
  });

  testWidgets('tapping a duplicate in the native queue seeks its occurrence', (
    tester,
  ) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final commands = <MethodCall>[];
    var revision = 7;
    var failRead = false;
    late MockStreamHandlerEventSink eventSink;
    messenger.setMockMethodCallHandler(methods, (call) async {
      commands.add(call);
      if (call.method == 'queueSnapshot') {
        if (failRead) throw PlatformException(code: 'unavailable');
        return {
          'revision': revision,
          'items': [
            {'id': 'a', 'title': 'First A', 'durationMs': 1000},
            {
              'id': 'a',
              'title': 'Second A',
              'nextUp': revision > 7,
              'durationMs': 1000,
            },
            {'id': 'b', 'title': 'Track B', 'durationMs': 2000},
          ],
        };
      }
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          eventSink = sink;
          sink.success({
            'trackId': 'a',
            'queueRevision': 7,
            'queueIndex': 0,
            'playing': false,
            'buffering': false,
            'positionMs': 100,
            'durationMs': 1000,
            'speed': 1.0,
            'hasNext': true,
            'hasPrevious': false,
            'exclusive': false,
            'output': 'system',
          });
        },
      ),
    );
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      debugDefaultTargetPlatformOverride = null;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NativeQueueList(player: player)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'second');
    await tester.pump();
    expect(find.text('First A'), findsNothing);
    await tester.tap(find.text('Second A'));
    await tester.pumpAndSettle();
    final edit = commands.singleWhere((call) => call.method == 'editQueue');
    expect(edit.arguments, {'action': 'play', 'revision': 7, 'index': 1});
    expect(commands.where((call) => call.method == 'play'), isEmpty);
    expect(find.text('Track B'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('Track B'), findsOneWidget);

    failRead = true;
    revision++;
    eventSink.success({
      'trackId': 'a',
      'queueRevision': revision,
      'queueIndex': 0,
      'playing': false,
      'buffering': false,
      'positionMs': 100,
      'durationMs': 1000,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    });
    await tester.pumpAndSettle();
    expect(
      tester.widget<QueueRow>(find.widgetWithText(QueueRow, 'Track B')).onTap,
      isNull,
    );
    failRead = false;
    final retry = find.byWidgetPredicate(
      (widget) => widget is TextButton && widget.onPressed != null,
    );
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(
      tester.widget<QueueRow>(find.widgetWithText(QueueRow, 'Track B')).onTap,
      isNotNull,
    );
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(1));

    // 移除先把这一行收起，收完才向原生提交，且只提交一次。
    await tester.drag(find.text('Track B'), const Offset(-500, 0));
    await tester.pump();
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(1));
    await tester.pumpAndSettle();
    final remove = commands.where((call) => call.method == 'editQueue').last;
    expect(remove.arguments, {
      'action': 'remove',
      'revision': revision,
      'index': 2,
    });
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(2));

    // 左滑：滑走后收起、提交一次；正在播放的那行滑不动。
    await tester.drag(find.text('First A'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(2));
    await tester.drag(find.text('Second A'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(3));
    expect(
      commands.where((call) => call.method == 'editQueue').last.arguments,
      {'action': 'remove', 'revision': revision, 'index': 1},
    );
    // 快照没变（移除未生效）时，滑出去的行回到原位。
    expect(find.text('Second A'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Second A')).dx,
      tester.getTopLeft(find.text('Track B')).dx,
    );
  });
}
