import 'package:flutter/services.dart';

final class SystemAudioFiles {
  const SystemAudioFiles();
  static const _channel = MethodChannel('app.echo.platform/library');

  Future<void> shareOriginal(String trackId) =>
      _channel.invokeMethod('shareOriginalAudio', {'trackId': trackId});
}
