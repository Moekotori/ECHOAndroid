import 'package:echo_mobile/features/settings/playback_dsp_binding.dart';
import 'package:echo_mobile/features/settings/playback_dsp_settings.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('applies and restores a catalog preset without another lookup', (
    tester,
  ) async {
    const channel = MethodChannel('app.echo.platform/playback');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    const configuration =
        '{"preampDb":-4,"bands":[{"type":"peak_dip","frequencyHz":3800,"gainDb":4,"q":1}]}';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'searchHeadphoneCatalog') return null;
      return {
        'cacheFallback': true,
        'brands': [
          {'id': 'sennheiser', 'name': 'Sennheiser', 'productCount': 1},
        ],
        'products': [
          {
            'id': 'sennheiser::hd600',
            'name': 'HD 600',
            'brand': 'Sennheiser',
            'presets': [
              {
                'id': 'opra:hd600',
                'model': 'Sennheiser HD 600',
                'author': 'Measurement author',
                'preampDb': -4,
                'filterCount': 1,
                'configuration': configuration,
              },
            ],
          },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final catalog = await HeadphoneCatalog.device!.search(
      HeadphoneCatalogSource.opra,
      brandId: 'sennheiser',
      query: 'HD 600',
      refresh: true,
    );
    expect(calls.single.arguments, {
      'source': 'opra',
      'brandId': 'sennheiser',
      'query': 'HD 600',
      'refresh': true,
    });
    expect(catalog.cacheFallback, isTrue);
    expect(catalog.brands.single.name, 'Sennheiser');
    final preset = catalog.products.single.presets.single;
    expect(preset.preampDb, -4);

    final store = MemorySettingsStore({'eqOn': true, 'eqPreamp': -2.0});
    final settings = await SettingsController.load(store);
    applyHeadphonePreset(settings, preset);
    await settings.flush();
    settings.dispose();

    final restored = await SettingsController.load(store);
    final binding = PlaybackDspBinding(restored, LocalPlayback.device!);
    addTearDown(restored.dispose);
    addTearDown(binding.dispose);
    await tester.pump();
    expect(calls.map((call) => call.method), [
      'searchHeadphoneCatalog',
      'setPlaybackDsp',
    ]);
    expect(calls.last.arguments['headphoneProfile'], preset.id);
    expect(calls.last.arguments['headphoneConfiguration'], configuration);
    expect(calls.last.arguments['enabled'], isTrue);
    expect(calls.last.arguments['preampDb'], -2);

    restored.set('headphoneOn', false);
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.last.arguments['headphoneProfile'], isNull);
    expect(calls.last.arguments.containsKey('headphoneConfiguration'), isFalse);
    expect(selectedHeadphonePresetId(restored), preset.id);
    await restored.flush();
  });
}
