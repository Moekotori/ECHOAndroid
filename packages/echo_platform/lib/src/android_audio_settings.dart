import 'package:flutter/services.dart';

/// Android session policies and the exclusive USB driver's configuration.
class AndroidAudioSettings {
  const AndroidAudioSettings();

  static const _playback = MethodChannel('app.echo.platform/playback');
  static const _library = MethodChannel('app.echo.platform/library');

  Future<void> setPlayerStatusBar({required bool hide}) =>
      _library.invokeMethod<void>('playerStatusBar', {'hide': hide});

  Future<Map<String, Object>> readLegacy() async {
    final values = await _library.invokeMapMethod<String, Object>(
      'readLegacyAudioSettings',
    );
    return values ?? {};
  }

  Future<void> setListeningPolicy({
    required String interruption,
    required bool pauseOnMute,
    required bool stopOnTaskRemoved,
    bool restartTrackOnLaunch = false,
    bool mediaModeButton = false,
    bool mediaStopButton = false,
  }) => _playback.invokeMethod<void>('setListeningPolicy', {
    'interruption': interruption,
    'pauseOnMute': pauseOnMute,
    'stopOnTaskRemoved': stopOnTaskRemoved,
    if (restartTrackOnLaunch) 'restartTrackOnLaunch': true,
    if (mediaModeButton) 'mediaModeButton': true,
    if (mediaStopButton) 'mediaStopButton': true,
  });

  Future<void> setUsbOptions(Map<String, Object> options) =>
      _playback.invokeMethod<void>('setUsbOptions', options);

  Future<Map<String, Object?>> usbDiagnostics() async =>
      await _playback.invokeMapMethod<String, Object?>('usbDiagnostics') ??
      const {};
}
