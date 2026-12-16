import 'package:flutter/services.dart';

final class LocalLibraryWatch {
  const LocalLibraryWatch();
  static const _channel = MethodChannel('app.echo.platform/library');

  Future<bool> readLegacyEnabled() async =>
      (await _channel.invokeMethod<bool>('readLegacyFolderWatch'))!;

  Future<void> setActive(bool active) =>
      _channel.invokeMethod('setAutoScan', {'active': active});
}
