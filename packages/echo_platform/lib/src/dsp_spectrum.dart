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

// Android 每个引擎只接收一个频谱订阅。页面交叉淡入时共用同一条广播，
// 最后一个监听者离开后再撤销采集，避免旧页面的 cancel 中断新页面。
final _events = const EventChannel(
  'app.echo.platform/playback/dsp-spectrum',
).receiveBroadcastStream().cast<Map<Object?, Object?>?>();

/// A null event clears the last window when the native PCM path stops producing.
Stream<DspSpectrumFrame?> watchDspSpectrum() => _events.map((data) {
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
