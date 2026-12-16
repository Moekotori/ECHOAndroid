import 'dart:async';
import 'dart:io';

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('echo_settings_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('写入后重新读取得到同样的值，坏文件和未知版本回到默认', () async {
    final file = File('${dir.path}/settings.json');
    final store = FileSettingsStore(file);
    expect(await store.load(), isEmpty);

    await store.save({
      'theme': '深色',
      'smartTransition': true,
      'lyricsSize': 26.0,
    });
    expect(await FileSettingsStore(file).load(), {
      'theme': '深色',
      'smartTransition': true,
      'lyricsSize': 26.0,
    });
    expect(File('${file.path}.tmp').existsSync(), isFalse);

    file.writeAsStringSync('{"version": 1, "values": ');
    expect(await store.load(), isEmpty);
    file.writeAsStringSync('{"version": 99, "values": {"theme": "深色"}}');
    expect(await store.load(), isEmpty);
  });

  test('只接受已知且类型一致的值，改动在 300 毫秒后合并写出', () async {
    final store = MemorySettingsStore({
      'theme': '深色',
      'lyricsSize': 26,
      'smartTransition': 'yes',
      'removedInNewVersion': true,
    });
    final settings = await SettingsController.load(store);
    expect(settings.text('theme'), '深色');
    expect(settings.number('lyricsSize'), 26.0);
    expect(settings.flag('smartTransition'), isFalse);

    settings
      ..set('textSize', '大')
      ..set('haptics', false);
    expect((await store.load())['textSize'], isNull);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final saved = await store.load();
    expect(saved['textSize'], '大');
    expect(saved['haptics'], false);
    expect(saved.containsKey('removedInNewVersion'), isFalse);
    settings.dispose();
  });

  test('旧声道校准在载入和还原后继续生效，显式关闭优先', () async {
    final settings = await SettingsController.load(
      MemorySettingsStore({'channel.left.delay': 3.5}),
    );
    addTearDown(settings.dispose);
    expect(settings.flag('channelSidesOn'), isTrue);
    settings.restorePreferences({
      'channel.right.invert': true,
      'channelSidesOn': false,
    });
    expect(settings.flag('channelSidesOn'), isFalse);
    settings.restorePreferences({'channel.right.invert': true});
    expect(settings.flag('channelSidesOn'), isTrue);
    final disabled = SettingsController(
      initial: {'channel.left.gain': -3.0, 'channelSidesOn': false},
    );
    addTearDown(disabled.dispose);
    expect(disabled.flag('channelSidesOn'), isFalse);
  });

  test('overlapping flushes persist the newest settings last', () async {
    final store = _DelayedSettingsStore();
    final settings = SettingsController(store: store);
    addTearDown(settings.dispose);
    settings.set('theme', '深色');
    final first = settings.flush();
    await store.firstWriteStarted.future;
    settings.set('theme', '浅色');
    final second = settings.flush();
    await Future<void>.delayed(Duration.zero);
    expect(store.writes, hasLength(1));
    store.releaseFirstWrite.complete();
    await Future.wait([first, second]);
    expect(store.writes.map((values) => values['theme']), ['深色', '浅色']);
    expect((await store.load())['theme'], '浅色');
  });

  testWidgets('启动时读到深色，第一帧就是深色', (tester) async {
    final settings = SettingsController(initial: {'theme': '深色'});
    addTearDown(settings.dispose);
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await tester.pump();
    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).brightness, Brightness.dark);
  });
}

class _DelayedSettingsStore extends MemorySettingsStore {
  final firstWriteStarted = Completer<void>();
  final releaseFirstWrite = Completer<void>();
  final writes = <Map<String, Object>>[];

  @override
  Future<void> save(Map<String, Object> values) async {
    writes.add(values);
    if (writes.length == 1) {
      firstWriteStarted.complete();
      await releaseFirstWrite.future;
    }
    await super.save(values);
  }
}
