import 'package:flutter/foundation.dart';

import 'settings_controller.dart';

bool get isIosAudioHost =>
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.iOS &&
    !const bool.fromEnvironment('ECHO_PREVIEW');

/// Exclusive output, PCM upsampling and the Android-only sound effects.
bool get supportsAndroidAudioControls =>
    kIsWeb ||
    defaultTargetPlatform != TargetPlatform.iOS ||
    const bool.fromEnvironment('ECHO_PREVIEW');

bool localDspBypassed(SettingsController settings) =>
    supportsAndroidAudioControls &&
    settings.flag('usbExclusive') &&
    settings.flag('bitPerfect');
