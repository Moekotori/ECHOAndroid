import 'dart:typed_data';

import 'package:flutter/services.dart';

class ChannelTestToneBackend {
  ChannelTestToneBackend(void Function()? onInterrupted) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'interrupted') onInterrupted?.call();
    });
  }

  static const _channel = MethodChannel('app.echo.platform/channel-test');
  Uint8List? _pcm;

  Future<void> play(
    Float32List samples,
    int rate,
    Duration duration,
    double left,
    double right,
  ) => _channel.invokeMethod<void>('play', {
    'samples': _pcm ??= _pcm16(samples),
    'rate': rate,
    'durationMs': duration.inMilliseconds,
    'left': left,
    'right': right,
  });

  Future<void> setGains(double left, double right) =>
      _channel.invokeMethod<void>('gain', {'left': left, 'right': right});

  Future<void> stop() => _channel.invokeMethod<void>('stop');

  Future<void> close() {
    _channel.setMethodCallHandler(null);
    return stop();
  }

  Uint8List _pcm16(Float32List samples) {
    final pcm = ByteData(samples.length * 2);
    for (var i = 0; i < samples.length; i++) {
      pcm.setInt16(i * 2, (samples[i] * 32767).round(), Endian.little);
    }
    return pcm.buffer.asUint8List();
  }
}
