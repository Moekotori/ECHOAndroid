import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show VoidCallback, kIsWeb;

import 'app_updates.dart';
import 'channel_test_tone_native.dart'
    if (dart.library.js_interop) 'channel_test_tone_web.dart';

enum ChannelTestMode {
  left,
  center,
  right;

  Duration get duration => Duration(seconds: this == center ? 15 : 2);
}

typedef ChannelTestGains = ({double left, double right});

ChannelTestGains channelTestGains(
  ChannelTestMode mode,
  double balance, {
  required bool constantPower,
}) {
  if (mode == ChannelTestMode.left) return (left: 1, right: 0);
  if (mode == ChannelTestMode.right) return (left: 0, right: 1);
  final pan = balance.clamp(-1.0, 1.0);
  if (!constantPower) {
    return (left: 1 - math.max(0.0, pan), right: 1 + math.min(0.0, pan));
  }
  // Same panning law as Android's EchoChannelBalance.writeBalanceGains.
  final angle = (pan + 1) * math.pi / 4;
  return (
    left: (math.cos(angle) * math.sqrt2).clamp(0.0, 1.0),
    right: (math.sin(angle) * math.sqrt2).clamp(0.0, 1.0),
  );
}

/// A low-level, band-limited mono signal duplicated to the two output channels.
class ChannelTestTone {
  ChannelTestTone({VoidCallback? onInterrupted})
    : _backend = ChannelTestToneBackend(onInterrupted);

  static const _rate = 48000;
  static final _samples = _makeSamples();
  static bool get available => AppUpdates.isAndroid || kIsWeb;

  final ChannelTestToneBackend _backend;

  Future<void> play(ChannelTestMode mode, ChannelTestGains gains) =>
      _backend.play(_samples, _rate, mode.duration, gains.left, gains.right);

  Future<void> setGains(ChannelTestGains gains) =>
      _backend.setGains(gains.left, gains.right);

  Future<void> stop() => _backend.stop();

  Future<void> close() => _backend.close();

  static Float32List _makeSamples() {
    const frequencies = [174, 266, 378, 558, 794, 1126, 1618, 2242, 3278, 4598];
    final samples = Float32List(_rate ~/ 2);
    for (final (band, frequency) in frequencies.indexed) {
      final step = 2 * math.pi * frequency / _rate;
      final phase = band * 2.4;
      final amplitude = .006 / (1 + .08 * band);
      for (var i = 0; i < samples.length; i++) {
        samples[i] += math.sin(i * step + phase) * amplitude;
      }
    }
    const fade = _rate ~/ 200;
    for (var i = 0; i < fade; i++) {
      final gain = i / fade;
      samples[i] *= gain;
      samples[samples.length - 1 - i] *= gain;
    }
    return samples;
  }
}
