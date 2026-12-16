import 'package:flutter/services.dart';

/// Android's document picker and application-owned lyric font.
final class LocalLyricsFont {
  const LocalLyricsFont();

  static const _methods = MethodChannel('app.echo.platform/library');

  Future<Uint8List?> load() =>
      _methods.invokeMethod<Uint8List>('loadLyricsFont');
  Future<Uint8List?> pick() =>
      _methods.invokeMethod<Uint8List>('importLyricsFont');
  Future<void> reset() => _methods.invokeMethod<void>('resetLyricsFont');
}
