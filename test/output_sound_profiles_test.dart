import 'dart:convert';

import 'package:echo_mobile/features/settings/output_sound_profiles.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('output defaults switch named profiles and restore regular sound', () {
    final settings = SettingsController();
    addTearDown(settings.dispose);
    settings.setAll({'eqOn': true, 'eqPreamp': -6.0, 'replayGainPreamp': -4.0});
    OutputSoundProfiles(settings).save('Desk');
    settings.setAll({'eqPreamp': -3.0, 'replayGainPreamp': -1.0});
    OutputSoundProfiles(settings).save('Travel');
    settings.setAll({'eqOn': false, 'replayGainPreamp': 0.0});
    settings.set('bitPerfect', true);

    OutputSoundProfiles(settings).setDefault('usb', 'Desk');
    expect(OutputSoundProfiles(settings).activeName, 'Desk');
    expect(settings.number('replayGainPreamp'), -4.0);
    expect(settings.flag('bitPerfect'), isTrue);

    OutputSoundProfiles(settings).setDefault('bluetooth', 'Travel');
    OutputSoundProfiles(settings).rename('Desk', 'Headphones');
    OutputSoundProfiles(settings).applyDeviceDefault('usb');
    expect(OutputSoundProfiles(settings).activeName, 'Headphones');
    expect(settings.number('eqPreamp'), -6.0);

    OutputSoundProfiles(settings).applyDeviceDefault('bluetooth');
    expect(OutputSoundProfiles(settings).activeName, 'Travel');
    OutputSoundProfiles(settings).applyDeviceDefault(null);
    expect(settings.flag('eqOn'), isFalse);
    expect(settings.number('replayGainPreamp'), 0);
  });

  test('older device settings remain available after choosing a scheme', () {
    final settings = SettingsController();
    addTearDown(settings.dispose);
    settings.set(
      'outputSoundProfiles',
      jsonEncode({
        'usb': {'eqOn': true, 'eqPreamp': -2},
      }),
    );
    OutputSoundProfiles(settings).applyDeviceDefault('usb');
    expect(settings.number('eqPreamp'), -2);

    settings.set('eqPreamp', -8.0);
    OutputSoundProfiles(settings).save('Night');
    OutputSoundProfiles(settings).setDefault('usb', 'Night');
    OutputSoundProfiles(settings).remove('Night', 'usb');
    expect(OutputSoundProfiles(settings).defaultChoice('usb'), isEmpty);
    expect(settings.flag('eqOn'), isFalse);
    expect(OutputSoundProfiles(settings).hasLegacy('usb'), isTrue);

    OutputSoundProfiles(
      settings,
    ).setDefault('usb', OutputSoundProfiles.legacyChoice);
    expect(settings.number('eqPreamp'), -2);
  });

  test(
    'schemes restore their strength and older headphone schemes use 100%',
    () {
      final settings = SettingsController(
        initial: {
          'soundSchemes': jsonEncode({
            'Old': {'headphoneOn': true},
          }),
        },
      );
      addTearDown(settings.dispose);
      settings.set('headphoneStrength', 65.0);
      OutputSoundProfiles(settings).save('New');

      OutputSoundProfiles(settings).apply('Old');
      expect(settings.number('headphoneStrength'), 100);
      OutputSoundProfiles(settings).apply('New');
      expect(settings.number('headphoneStrength'), 65);
    },
  );
}
