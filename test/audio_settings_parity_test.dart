import 'dart:convert';

import 'package:echo_mobile/features/headphone/ios_autoeq_catalog.dart';
import 'package:echo_mobile/features/settings/settings_catalog.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/l10n/generated/app_localizations_en.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'legacy playback and DAC preferences fill missing settings once',
    () async {
      final store = MemorySettingsStore({'audioInterruptionPolicy': 'duck'});
      var reads = 0;
      Future<Map<String, Object>> legacy() async {
        reads++;
        return {
          'audioInterruptionPolicy': 'pause',
          'mixWithOtherApps': true,
          'pauseOnMute': true,
          'stopOnTaskRemoved': true,
          'usbSampleRate': '96000',
          'usbBitDepth': '24',
          'usbChannels': '2',
          'usbKeepAlive': true,
          'usbKeepAliveByDevice': '{"12:34":false}',
          'usbDopLimits': '{"12:34":2822400}',
          'usbVolumeMode': 'auto',
          'usbBufferMode': 'balanced',
          'eqPortablePresets': '[]',
        };
      }

      for (var i = 0; i < 2; i++) {
        final settings = await SettingsController.load(
          store,
          readLegacyAudio: legacy,
        );
        expect(settings.text('audioInterruptionPolicy'), 'duck');
        expect(settings.flag('mixWithOtherApps'), isTrue);
        expect(settings.flag('pauseOnMute'), isTrue);
        expect(settings.flag('stopOnTaskRemoved'), isTrue);
        expect(settings.text('usbSampleRate'), '96000');
        expect(settings.text('usbKeepAliveByDevice'), '{"12:34":false}');
        expect(settings.text('usbDopLimits'), '{"12:34":2822400}');
        expect(settings.text('usbVolumeMode'), 'auto');
        expect(settings.text('usbBufferMode'), 'balanced');
        settings.dispose();
      }
      expect(reads, 1);
    },
  );

  test('iOS exposes PCM effects and hides Android-only output controls', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final l10n = AppLocalizationsEn();
    final pages = settingsCatalog(l10n);
    for (final id in [
      'sound',
      'effects',
      'eq',
      'dsp',
      'loudness',
      'headphoneEq',
      'mseb',
      'balance',
    ]) {
      expect(pages, contains(id));
    }
    for (final id in ['usbAdvanced', 'upsampling', 'soundPresets']) {
      expect(pages, isNot(contains(id)));
    }
    expect(
      SettingsSearchIndex(
        l10n,
      ).search(l10n.equalizer).map((hit) => hit.page.id),
      contains('eq'),
    );
  });

  test(
    'iOS AutoEq reads the bundled correction curve with its original ID',
    () async {
      const catalog = IosAutoEqCatalog();
      const id = 'autoeq:ee7731c015145e1f08de';
      final configuration = await catalog.configuration(id);
      expect(configuration, isNotNull);
      final decoded = jsonDecode(configuration!) as Map<String, Object?>;
      expect(decoded['preampDb'], isA<num>());
      expect(decoded['bands'], isNotEmpty);
      final result = await catalog.search(
        HeadphoneCatalogSource.autoEq,
        query: 'HD 600',
      );
      expect(
        result.products
            .expand((product) => product.presets)
            .map((preset) => preset.id),
        contains(id),
      );
    },
  );
}
