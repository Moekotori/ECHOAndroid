import 'package:flutter/services.dart';

/// Uploads from a browser on the same Wi-Fi. The receiving page owns the session.
class WifiTransfer {
  const WifiTransfer();

  static const _methods = MethodChannel('app.echo.platform/wifi-transfer');
  static const _events = EventChannel('app.echo.platform/wifi-transfer/state');

  Stream<Map<Object?, Object?>> get states =>
      _events.receiveBroadcastStream().cast<Map<Object?, Object?>>();
  Future<void> choose() => _methods.invokeMethod<void>('choose');
  Future<void> start() => _methods.invokeMethod<void>('start');
  Future<void> stop() => _methods.invokeMethod<void>('stop');
  Future<void> scan() => _methods.invokeMethod<void>('scan');
}
