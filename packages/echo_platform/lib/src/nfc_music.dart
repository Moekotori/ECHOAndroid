import 'package:flutter/services.dart';

class NfcMusic {
  const NfcMusic();

  static const _methods = MethodChannel('app.echo.platform/nfc-music');
  static const _events = EventChannel('app.echo.platform/nfc-music/state');

  Future<bool> supported() async {
    try {
      return await _methods.invokeMethod<bool>('supported') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Stream<Map<Object?, Object?>?> get states =>
      _events.receiveBroadcastStream().cast<Map<Object?, Object?>?>();

  Future<void> prepare(String kind, String id, String label) => _methods
      .invokeMethod<void>('prepare', {'kind': kind, 'id': id, 'label': label});

  Future<void> action(String name, [Map<String, Object?>? args]) =>
      _methods.invokeMethod<void>(name, args);
}
