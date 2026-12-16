import 'package:flutter/services.dart';

class AppPermissions {
  const AppPermissions();

  static const _channel = MethodChannel('app.echo.platform/library');

  Future<({bool audio, bool notifications})> read() async {
    final values = (await _channel.invokeMapMethod<String, bool>(
      'appPermissions',
    ))!;
    return (
      audio: values['audio'] == true,
      notifications: values['notifications'] == true,
    );
  }

  Future<void> openSettings() =>
      _channel.invokeMethod<void>('openAppPermissions');

  Future<void> requestAudioAccess() async {
    await _channel.invokeMethod<bool>('requestAudioAccess');
  }

  Future<void> requestNotifications() async {
    await _channel.invokeMethod<bool>('requestNotifications');
  }

  Future<bool> requestLocalNetwork() async =>
      await _channel.invokeMethod<bool>('requestLocalNetwork') ?? false;
}
