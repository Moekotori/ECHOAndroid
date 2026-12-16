import 'dart:convert';
import 'dart:math' as math;

import '../settings/filter_response.dart';

/// 校正滤波器的一段，字段与原生 `MobileHeadphoneCorrectionCodec` 写出的 JSON 一致。
typedef CorrectionBand = ({
  String type,
  double frequency,
  double gain,
  double? q,
  double? slope,
});

/// 一份校正曲线：前级增益和滤波器。
final class CorrectionCurve {
  const CorrectionCurve({required this.preampDb, required this.bands});

  final double preampDb;
  final List<CorrectionBand> bands;

  // Pass and notch filters do not have an adjustable gain in the native EQ.
  bool get supportsStrength => bands.every(
    (band) => const {'peak_dip', 'low_shelf', 'high_shelf'}.contains(band.type),
  );

  String configurationAtStrength(double strength) => jsonEncode({
    'preampDb': preampDb * strength,
    'bands': [
      for (final band in bands)
        {
          'type': band.type,
          'frequencyHz': band.frequency,
          'gainDb': band.gain * strength,
          if (band.q != null) 'q': band.q,
          if (band.slope != null) 'slope': band.slope,
        },
    ],
  });

  /// 读预设随附的 `configuration`；格式不对时返回 null，页面只是不画曲线。
  static CorrectionCurve? parse(String configuration) {
    if (configuration.isEmpty) return null;
    try {
      final json = jsonDecode(configuration);
      if (json case {
        'preampDb': final num preamp,
        'bands': final List<Object?> bands,
      }) {
        final parsed = <CorrectionBand>[];
        for (final band in bands) {
          if (band case {
            'type': final String type,
            'frequencyHz': final num frequency,
            'gainDb': final num gain,
          }) {
            final map = band as Map;
            final q = map['q'];
            final slope = map['slope'];
            parsed.add((
              type: correctionFilterType(type),
              frequency: frequency.toDouble(),
              gain: gain.toDouble(),
              q: q is num ? q.toDouble() : null,
              slope: slope is num ? slope.toDouble() : null,
            ));
          } else {
            return null;
          }
        }
        if (parsed.isEmpty) return null;
        return CorrectionCurve(preampDb: preamp.toDouble(), bands: parsed);
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}

/// 与原生 `EchoEqFilterType.normalize` 相同的别名归并。
String correctionFilterType(String raw) =>
    switch (raw.toLowerCase().replaceAll('-', '_').replaceAll(' ', '_')) {
      'peak' || 'peaking' || 'peak_dip' || 'peakdip' => 'peak_dip',
      'low_shelf' || 'lowshelf' || 'low_shelve' => 'low_shelf',
      'high_shelf' || 'highshelf' || 'high_shelve' => 'high_shelf',
      'band_stop' || 'bandstop' || 'notch' => 'band_stop',
      'band_pass' || 'bandpass' => 'band_pass',
      'low_pass' || 'lowpass' => 'low_pass',
      'high_pass' || 'highpass' => 'high_pass',
      final other => other,
    };

/// 曲线在 20 Hz–20 kHz 对数轴上的取样点数。
const correctionPoints = 96;

/// 各取样点的频率。
final correctionFrequencies = List<double>.unmodifiable([
  for (var i = 0; i < correctionPoints; i++)
    20 * math.pow(1000, i / (correctionPoints - 1)).toDouble(),
]);

/// 平直曲线，用于未选择、按住对比和进页起点。
final flatCorrection = List<double>.unmodifiable(
  List<double>.filled(correctionPoints, 0),
);

/// 取样点在横轴上的位置，0 到 1。
double correctionFraction(int index) => index / (correctionPoints - 1);

/// 各段滤波器中心在横轴上的位置，用来在曲线上标点。
List<double> correctionMarkers(String configuration) => [
  for (final b in CorrectionCurve.parse(configuration)?.bands ?? const [])
    if (b.frequency >= 20 && b.frequency <= 20000)
      correctionFrequencyFraction(b.frequency),
];

/// 频率在横轴上的位置，0 到 1。
double correctionFrequencyFraction(double hz) =>
    (math.log(hz / 20) / math.log(1000)).clamp(0.0, 1.0);

/// 各段滤波器叠加后的幅频响应（dB，不含前级）。
List<double> correctionResponse(CorrectionCurve curve) {
  final sections = [
    for (final b in curve.bands)
      ...biquadSections(
        type: b.type,
        frequency: b.frequency,
        gain: b.gain,
        q: b.q,
        slope: b.slope,
      ),
  ];
  return List<double>.unmodifiable(
    biquadResponse(sections, correctionFrequencies),
  );
}

final _cache = <String, List<double>?>{};

/// 按 `configuration` 缓存的响应；列表里的缩略曲线反复用到同一份。
List<double>? correctionResponseOf(String configuration) {
  if (configuration.isEmpty) return null;
  if (_cache.containsKey(configuration)) {
    final hit = _cache.remove(configuration);
    return _cache[configuration] = hit;
  }
  final curve = CorrectionCurve.parse(configuration);
  final response = curve == null ? null : correctionResponse(curve);
  _cache[configuration] = response;
  if (_cache.length > 256) _cache.remove(_cache.keys.first);
  return response;
}
