import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/playback_lyrics_sync.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_rows.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 蓝牙延迟补偿：默认关闭，打开后只在蓝牙输出时让歌词延后。
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const playback = MethodChannel('app.echo.platform/playback');
  const state = EventChannel('app.echo.platform/playback/state');
  const lyrics = MethodChannel('app.echo.platform/playback/lyrics');

  test('默认关闭；旧存档里的 180 ms 不会自己生效', () {
    expect(SettingsController().bluetoothLyricsDelayMs, 0);
    final upgraded = SettingsController(initial: {'btDelay': 180.0});
    expect(upgraded.bluetoothLyricsDelayMs, 0);
    upgraded.set('btDelayOn', true);
    expect(upgraded.bluetoothLyricsDelayMs, 180);
    upgraded.set('btDelay', 260.0);
    expect(upgraded.bluetoothLyricsDelayMs, 260);
    upgraded.set('btDelayOn', false);
    expect(upgraded.bluetoothLyricsDelayMs, 0);
  });

  testWidgets('只有原生层报蓝牙输出时才算蓝牙', (tester) async {
    late MockStreamHandlerEventSink sink;
    messenger.setMockMethodCallHandler(playback, (_) async => null);
    messenger.setMockStreamHandler(
      state,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(playback, null);
      messenger.setMockStreamHandler(state, null);
    });
    await tester.pump();
    var notified = 0;
    player.addListener(() => notified++);
    Future<void> publish(String? kind) async {
      sink.success({
        'trackId': 'a',
        'playing': true,
        'buffering': false,
        'positionMs': 0,
        'durationMs': 60_000,
        'speed': 1.0,
        'hasNext': false,
        'hasPrevious': false,
        'exclusive': false,
        'output': 'system',
        'audioRouteKind': kind,
      });
      await tester.pump();
    }

    await publish(null);
    expect(player.onBluetoothOutput, isFalse);
    final before = notified;
    await publish('bluetooth');
    expect(player.onBluetoothOutput, isTrue);
    expect(notified, greaterThan(before));
    await publish('usb');
    expect(player.onBluetoothOutput, isFalse);
    expect(PlayerController().onBluetoothOutput, isFalse);
  });

  testWidgets('间奏与曲尾各发一个空行标记，重叠时不清掉下一句', (tester) async {
    late MockStreamHandlerEventSink sink;
    messenger.setMockMethodCallHandler(playback, (_) async => null);
    messenger.setMockStreamHandler(
      state,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    List<dynamic>? sent;
    var publications = 0;
    messenger.setMockMethodCallHandler(lyrics, (call) async {
      if (call.method == 'setLyrics') {
        if ((call.arguments as Map)['trackId'] != null) publications++;
        sent = (call.arguments as Map)['lines'] as List;
      }
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final settings = SettingsController(initial: {'lockLyrics': true});
    Duration ms(int value) => Duration(milliseconds: value);
    final sync = PlaybackLyricsSync(
      player,
      settings,
      (_) async => [
        LyricLine(ms(0), ''),
        LyricLine(ms(1000), '一', end: ms(1800), translation: 'One'),
        LyricLine(ms(1500), '和', end: ms(2100), background: true),
        LyricLine(ms(1900), '  '),
        LyricLine(ms(2200), ''),
        LyricLine(ms(3000), '二', end: ms(5000), romanization: 'èr'),
        LyricLine(ms(4000), '三', end: ms(5500)),
        LyricLine(ms(5500), ''),
        LyricLine.timed(ms(6000), [LyricWord(ms(6000), '四', end: ms(6400))]),
      ],
    );
    addTearDown(() {
      sync.dispose();
      player.dispose();
      settings.dispose();
      messenger.setMockMethodCallHandler(playback, null);
      messenger.setMockMethodCallHandler(lyrics, null);
      messenger.setMockStreamHandler(state, null);
    });
    sync.start(background: true);
    await tester.pump();
    sink.success({
      'trackId': 'a',
      'title': 'Song',
      'durationMs': 8000,
      'playing': true,
      'buffering': false,
      'positionMs': 0,
      'speed': 1.0,
      'hasNext': false,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    });
    await tester.pump();
    expect(sent, isNotNull);
    expect(sent!.map((row) => row['atMs']), [
      1000,
      1800,
      3000,
      4000,
      5500,
      6000,
      6400,
    ]);
    expect(sent!.map((row) => row['text']), ['一', '', '二', '三', '', '四', '']);
    expect(sent!.first['translation'], 'One');
    expect(sent![2]['translation'], 'èr');
    expect(publications, 1);
    settings.set('miniTranslation', true);
    player.refreshLyrics('other');
    await tester.pump();
    expect(publications, 1);
    player.refreshLyrics('a');
    await tester.pump();
    expect(publications, 2);
  });

  testWidgets('通知和悬浮歌词拿到的补偿跟着开关走', (tester) async {
    final delays = <Object?>[];
    messenger.setMockMethodCallHandler(lyrics, (call) async {
      if (call.method == 'setOptions') {
        delays.add((call.arguments as Map)['bluetoothDelayMs']);
      }
      return null;
    });
    final player = PlayerController();
    final settings = SettingsController();
    final sync = PlaybackLyricsSync(player, settings, (_) async => const []);
    addTearDown(() {
      sync.dispose();
      player.dispose();
      settings.dispose();
      messenger.setMockMethodCallHandler(lyrics, null);
    });
    sync.start(background: false);
    await tester.pump();
    expect(delays, [0]);
    settings.set('btDelayOn', true);
    await tester.pump();
    expect(delays, [0, 180]);
    settings.set('btDelay', 300.0);
    await tester.pump();
    expect(delays, [0, 180, 300]);
    settings.set('btDelayOn', false);
    await tester.pump();
    expect(delays.last, 0);
  });

  testWidgets('歌词设置里打开开关后才出现延后时间', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
    }

    await settle();
    await tester.tap(find.bySemanticsLabel('设置'));
    await settle();
    await tester.tap(find.text('歌词'));
    await settle();
    final row = find.ancestor(
      of: find.text('蓝牙延迟补偿'),
      matching: find.byType(SettingRowBody),
    );
    await tester.scrollUntilVisible(row, 200);
    await settle();
    expect(find.text('延后时间'), findsNothing);
    await tester.tap(
      find.descendant(of: row, matching: find.byType(EchoSwitch)),
    );
    await settle();
    expect(find.text('延后时间'), findsOneWidget);
    expect(find.text('180 ms'), findsOneWidget);
  });
}
