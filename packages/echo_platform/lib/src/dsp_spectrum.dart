import 'package:flutter/services.dart';

typedef DspSpectrumFrame = ({
  int maxHz,
  List<double> before,
  List<double> after,
  int clippedSamples,
  double? outputPeakDbfs,
  double? outputRmsDbfs,
  double? inputRmsDbfs,
  double? outputLeftPeakDbfs,
  double? outputRightPeakDbfs,
});

const _events = EventChannel('app.echo.platform/playback/dsp-spectrum');

/// A null event clears the last window when the native PCM path stops producing.
Stream<DspSpectrumFrame?> watchDspSpectrum() =>
    _events.receiveBroadcastStream().cast<Map<Object?, Object?>?>().map((data) {
      if (data == null) return null;
      return (
        maxHz: data['maxHz']! as int,
        before: (data['before']! as List).cast<double>(),
        after: (data['after']! as List).cast<double>(),
        clippedSamples: data['clippedSamples']! as int,
        outputPeakDbfs: (data['outputPeakDbfs'] as num?)?.toDouble(),
        outputRmsDbfs: (data['outputRmsDbfs'] as num?)?.toDouble(),
        inputRmsDbfs: (data['inputRmsDbfs'] as num?)?.toDouble(),
        outputLeftPeakDbfs: (data['outputLeftPeakDbfs'] as num?)?.toDouble(),
        outputRightPeakDbfs: (data['outputRightPeakDbfs'] as num?)?.toDouble(),
      );
    });
