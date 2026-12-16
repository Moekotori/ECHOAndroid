import 'package:flutter/services.dart';

class OfflineAudio {
  const OfflineAudio();
  static const _methods = MethodChannel('app.echo.platform/library');

  Future<List<Map<Object?, Object?>>> saved() async =>
      await _methods.invokeListMethod<Map<Object?, Object?>>(
        'offlineDownloads',
      ) ??
      [];

  Future<void> play(String id) =>
      _methods.invokeMethod<void>('playOfflineDownload', {'id': id});

  Future<void> download(String source, String key, String name) =>
      _methods.invokeMethod<void>('downloadOfflineCloud', {
        'source': source,
        'key': key,
        'name': name,
      });
}
