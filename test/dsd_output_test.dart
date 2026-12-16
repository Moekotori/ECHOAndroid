import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  test(
    'DSD defaults to Auto and upgrades the old saved DoP default once',
    () async {
      final fresh = SettingsController();
      addTearDown(fresh.dispose);
      expect(fresh.dsdMode, LocalDsdMode.auto);

      final store = MemorySettingsStore({'dsdMode': 'dop'});
      final upgraded = await SettingsController.load(store);
      addTearDown(upgraded.dispose);
      expect(upgraded.dsdMode, LocalDsdMode.auto);

      upgraded.set('dsdMode', LocalDsdMode.dop.name);
      await upgraded.flush();
      final restored = await SettingsController.load(store);
      addTearDown(restored.dispose);
      expect(restored.dsdMode, LocalDsdMode.dop);
    },
  );

  test('DSD uses stable mode IDs and keeps a legacy PCM preference', () async {
    final store = MemorySettingsStore({'dsdMode': '转换为 PCM'});
    final settings = await SettingsController.load(store);
    addTearDown(settings.dispose);
    expect(settings.dsdMode, LocalDsdMode.pcm);

    settings.set('dsdMode', LocalDsdMode.native.name);
    await settings.flush();
    final restored = await SettingsController.load(store);
    addTearDown(restored.dispose);

    const channel = MethodChannel('app.echo.platform/playback');
    MethodCall? request;
    messenger.setMockMethodCallHandler(channel, (call) async {
      request = call;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await LocalPlayback.device!.setDsdMode(restored.dsdMode);
    expect(request?.method, 'setDsdMode');
    expect(request?.arguments, {'mode': 'native'});
    await LocalPlayback.device!.setDsdMode(LocalDsdMode.auto);
    expect(request?.arguments, {'mode': 'auto'});
  });
}
