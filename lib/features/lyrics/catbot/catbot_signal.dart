import 'dart:typed_data';

/// 舞台读的音频数据：整首波形、某一时刻的频谱和节拍。
///
/// 正式接线时由播放器的频谱帧与原生分析提供；预览用 `SampleCatbotSignal`。
abstract class CatbotSignal {
  const CatbotSignal();

  /// 整首的峰值，0–1，从头到尾等距。空表示还没分析出来。
  Float32List get waveform;

  /// 按对数频率等分成 [out].length 段，写入 0–1 的能量。
  /// CatBot 使用 20 Hz–24 kHz 刻度，Hyperlane 使用原生分析器的有效频带。
  /// 返回 false 表示这一刻没有频谱（暂停、没数据），调用方让柱子落下。
  bool spectrum(Duration at, Float32List out);

  /// 低频能量 0–1，圆环里的脉冲环用。
  double bass(Duration at);

  double? get bpm;
}
