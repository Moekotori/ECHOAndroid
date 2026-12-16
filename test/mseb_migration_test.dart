import 'package:echo_mobile/features/settings/playback_dsp_settings.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an empty legacy store leaves the settings file alone', () async {
    final store = MemorySettingsStore({'other': 'saved'});
    final settings = await SettingsController.load(
      store,
      readLegacyMseb: () async => {},
    );
    expect(await store.load(), {'other': 'saved'});
    settings.dispose();
  });

  test(
    'restores legacy tuning once and keeps existing Flutter values',
    () async {
      const channel = MethodChannel('app.echo.platform/library');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var reads = 0;
      const bank = '[{"name":"旧预设","values":[1,2,3,4,5,6,7,8,9,10]}]';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readLegacyMseb');
        reads++;
        return {
          'enabled': true,
          'values': List.generate(10, (i) => i + 1.0),
          'presets': bank,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = MemorySettingsStore({'mseb.air': -8.0, 'other': 'saved'});
      final first = await SettingsController.load(
        store,
        readLegacyMseb: readLegacyMsebSettings,
      );
      expect(playbackDspOptions(first).mseb!.values, [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        -8,
      ]);
      expect(first.text('msebUserPresets'), bank);
      expect((await store.load())['other'], 'saved');
      first.dispose();
      final reopened = await SettingsController.load(
        store,
        readLegacyMseb: readLegacyMsebSettings,
      );
      expect(reads, 1);
      expect(reopened.text('msebUserPresets'), bank);
      reopened.dispose();
    },
  );

  test(
    'failed legacy read retries while explicit edits take precedence',
    () async {
      final store = MemorySettingsStore();
      final first = await SettingsController.load(
        store,
        readLegacyMseb: () async {
          throw PlatformException(code: 'unavailable');
        },
      );
      first.setAll({'mseb.air': 0.0});
      first.set('msebOn', false);
      first.set('theme', '深色');
      await first.flush();
      first.dispose();
      expect((await store.load()).containsKey('mseb.voice'), isFalse);
      final next = await SettingsController.load(
        store,
        readLegacyMseb: () async => {
          'mseb.air': 30.0,
          'mseb.voice': 20.0,
          'msebOn': true,
        },
      );
      expect(next.flag('msebOn'), isFalse);
      expect(next.number('mseb.air'), 0.0);
      expect(next.number('mseb.voice'), 20.0);
      next.dispose();
    },
  );
}
