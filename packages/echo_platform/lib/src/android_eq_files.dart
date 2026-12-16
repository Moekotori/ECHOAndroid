import 'package:flutter/services.dart';

class AndroidEqFiles {
  const AndroidEqFiles();

  static const _channel = MethodChannel('app.echo.platform/library');

  Future<List<Map<String, Object?>>?> pick() => _read('pickEqPresets');

  Future<List<Map<String, Object?>>> merge({
    required List<Map<String, Object?>> current,
    required List<Map<String, Object?>> incoming,
    required String policy,
  }) async => (await _read('mergeEqPresets', {
    'current': current,
    'incoming': incoming,
    'policy': policy,
  }))!;

  Future<bool> save(
    List<Map<String, Object?>> presets, {
    required bool pcJson,
  }) async =>
      await _channel.invokeMethod<bool>('exportEqPresets', {
        'presets': presets,
        'pcJson': pcJson,
      }) ??
      false;

  Future<List<Map<String, Object?>>?> _read(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final rows = await _channel.invokeListMethod<Object?>(method, arguments);
    return rows?.map((row) => Map<String, Object?>.from(row as Map)).toList();
  }
}
