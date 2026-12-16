import 'dart:convert';

import 'package:flutter/services.dart';

/// Delegates data updates to the same Room repository as the device library.
class EchoLocalSync {
  const EchoLocalSync();

  static const _channel = MethodChannel('app.echo.platform/library');

  Future<Map<String, dynamic>> call(
    String operation, [
    Map<String, dynamic> payload = const {},
  ]) async {
    final result = await _channel.invokeMethod<String>('echoLinkLocalSync', {
      'operation': operation,
      'payload': jsonEncode(payload),
    });
    return jsonDecode(result!) as Map<String, dynamic>;
  }

  Future<int> lyricsOffset(String id) async =>
      (await call('lyricsOffset', {'id': id}))['offsetMs'] as int;
}
