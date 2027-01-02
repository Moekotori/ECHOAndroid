import 'package:flutter/services.dart';

/// System document picker and the app's private lyric font on Android and iOS.
final class LocalLyricsFont {
  const LocalLyricsFont();

  static const _methods = MethodChannel('app.echo.platform/library');

  Future<Uint8List?> load() =>
      _methods.invokeMethod<Uint8List>('loadLyricsFont');
  Future<Uint8List?> pick() =>
      _methods.invokeMethod<Uint8List>('importLyricsFont');
  Future<void> reset() => _methods.invokeMethod<void>('resetLyricsFont');
}
