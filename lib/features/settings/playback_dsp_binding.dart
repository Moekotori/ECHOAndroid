import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';

import 'equalizer_presets.dart';
import 'playback_dsp_settings.dart';
import 'parametric_equalizer.dart';
import 'settings_controller.dart';

/// The settings file owns the DSP preferences. Send the current snapshot on startup and
/// coalesce a drag while allowing at most one platform call in flight.
class PlaybackDspBinding {
  PlaybackDspBinding(this.settings, this.playback, {this.resolveHeadphone}) {
    settings.addListener(_schedule);
    unawaited(_send());
  }

  final SettingsController settings;
  final LocalPlayback playback;
  final Future<String?> Function(String)? resolveHeadphone;
  Timer? _timer;
  bool _sending = false, _dirty = false, _disposed = false;
  ({bool enabled, double preamp, PlaybackDspOptions dsp})? _lastOptions;
  List<double>? _lastGains;
  List<PlaybackParametricBand>? _lastBands;

  void _schedule() {
    if (_disposed) return;
    if (_sending) {
      _dirty = true;
      return;
    }
    _timer ??= Timer(const Duration(milliseconds: 64), () {
      _timer = null;
      unawaited(_send());
    });
  }

  Future<void> _send() async {
    final audition = settings.soundAudition;
    final needsResolution =
        resolveHeadphone != null &&
        settings.flag('headphoneOn') &&
        !settings.headphoneAuditionBypass &&
        settings.text('headphoneConfiguration').isEmpty;
    final source = audition == null && !needsResolution
        ? settings
        : SettingsController(
            initial: {...settings.backupPreferences(), ...?audition},
          );
    final enabled = source.flag('eqOn') && !settings.eqAuditionBypass;
    final preamp = source.number('eqPreamp');
    final requested = playbackDspOptions(source);
    final profile = requested.headphoneProfile;
    // 参数模式下图示曲线不参与；滤波器删光时原生收到平直的十段，而不是
    // 退回图示曲线。
    final gains = source.flag('peqEnabled')
        ? List<double>.filled(eqBands.length, 0)
        : eqGains(source);
    final bands = parametricEqualizerBands(source);
    _sending = true;
    _dirty = false;
    try {
      final fallback =
          resolveHeadphone != null &&
              profile != null &&
              requested.headphoneConfiguration == null
          ? await resolveHeadphone!(profile.id)
          : null;
      if (_disposed) return;
      final options = (
        enabled: enabled,
        preamp: preamp,
        dsp: fallback == null
            ? requested
            : playbackDspOptions(source, headphoneFallback: fallback),
      );
      if (_lastOptions == options &&
          listEquals(_lastGains, gains) &&
          listEquals(_lastBands, bands)) {
        if (!settings.dspFailed) settings.confirmSoundAudition(audition);
        return;
      }
      _lastOptions = options;
      _lastGains = gains;
      _lastBands = bands;
      await playback.setPlaybackDsp(
        equalizerEnabled: options.enabled,
        preampDb: options.preamp,
        gainsDb: gains,
        parametricBands: bands,
        options: options.dsp,
      );
      if (!_disposed) {
        settings.reportDspFailure(false);
        settings.confirmSoundAudition(audition);
      }
    } on Exception {
      if (!_disposed) settings.reportDspFailure(true);
    } finally {
      if (!identical(source, settings)) source.dispose();
      _sending = false;
      if (_dirty) _schedule();
    }
  }

  void retry() {
    if (settings.dspFailed) _lastOptions = null;
    _schedule();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    settings.removeListener(_schedule);
  }
}
