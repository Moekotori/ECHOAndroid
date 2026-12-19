import 'package:flutter/services.dart';

class PlaybackLyricsPresentation {
  const PlaybackLyricsPresentation();

  static const _channel = MethodChannel('app.echo.platform/playback/lyrics');

  Future<void> setOptions({
    required bool notification,
    required bool status,
    required bool floating,
    required int bluetoothDelayMs,
  }) => _channel.invokeMethod<void>('setOptions', {
    'notification': notification,
    'status': status,
    'floating': floating,
    'bluetoothDelayMs': bluetoothDelayMs,
  });

  Future<void> setBackground(bool background) =>
      _channel.invokeMethod<void>('setBackground', {'background': background});

  Future<void> setLyrics(
    String? trackId,
    List<Map<String, Object?>> lines, {
    bool notificationTranslation = false,
  }) => _channel.invokeMethod<void>('setLyrics', {
    'trackId': trackId,
    'lines': lines,
    if (notificationTranslation) 'notificationTranslation': true,
  });

  Future<void> openOverlayPermission() =>
      _channel.invokeMethod<void>('openOverlayPermission');
}
