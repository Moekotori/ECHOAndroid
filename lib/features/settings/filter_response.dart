import 'dart:math' as math;

/// RBJ 双二阶系数 (b0, b1, b2, a0, a1, a2)。
typedef Biquad = (double, double, double, double, double, double);

/// 画响应用的采样率；与原生 DSP 常见的 48 kHz 一致，20 kHz 以下差别可忽略。
const filterSampleRate = 48000.0;

/// 一段滤波器的双二阶节。[type] 用原生 `EchoEqFilterType` 的归一化名：
/// peak_dip、low_shelf、high_shelf、band_stop、band_pass、low_pass、high_pass。
/// 高低通按 [slope]（每 12 dB/oct 一节）串联。
List<Biquad> biquadSections({
  required String type,
  required double frequency,
  required double gain,
  double? q,
  double? slope,
}) {
  final f = frequency.clamp(1.0, filterSampleRate / 2 - 1);
  final w = 2 * math.pi * f / filterSampleRate;
  final cw = math.cos(w), sw = math.sin(w);
  final a = math.pow(10, gain / 40).toDouble();
  switch (type) {
    case 'low_pass' || 'high_pass':
      final alpha = sw / (2 * (q ?? .707));
      final low = type == 'low_pass';
      final k = low ? (1 - cw) / 2 : (1 + cw) / 2;
      final section = (
        k,
        low ? 1 - cw : -(1 + cw),
        k,
        1 + alpha,
        -2 * cw,
        1 - alpha,
      );
      return List.filled(math.max(1, ((slope ?? 12) / 12).round()), section);
    case 'band_stop':
      final alpha = sw / (2 * (q ?? 1));
      return [(1, -2 * cw, 1, 1 + alpha, -2 * cw, 1 - alpha)];
    case 'band_pass':
      final alpha = sw / (2 * (q ?? 1));
      return [(alpha, 0, -alpha, 1 + alpha, -2 * cw, 1 - alpha)];
    case 'low_shelf' || 'high_shelf':
      final alpha = sw / (2 * (q ?? .707));
      final s = 2 * math.sqrt(a) * alpha;
      if (type == 'low_shelf') {
        return [
          (
            a * ((a + 1) - (a - 1) * cw + s),
            2 * a * ((a - 1) - (a + 1) * cw),
            a * ((a + 1) - (a - 1) * cw - s),
            (a + 1) + (a - 1) * cw + s,
            -2 * ((a - 1) + (a + 1) * cw),
            (a + 1) + (a - 1) * cw - s,
          ),
        ];
      }
      return [
        (
          a * ((a + 1) + (a - 1) * cw + s),
          -2 * a * ((a - 1) + (a + 1) * cw),
          a * ((a + 1) + (a - 1) * cw - s),
          (a + 1) - (a - 1) * cw + s,
          2 * ((a - 1) - (a + 1) * cw),
          (a + 1) - (a - 1) * cw - s,
        ),
      ];
    default:
      final alpha = sw / (2 * (q ?? 1));
      return [
        (
          1 + alpha * a,
          -2 * cw,
          1 - alpha * a,
          1 + alpha / a,
          -2 * cw,
          1 - alpha / a,
        ),
      ];
  }
}

/// 一节在 [hz] 处的增益（dB）。
double biquadMagnitudeDb(Biquad s, double hz) => _magnitude(s, _Trig.of(hz));

/// 多节串联后在各频率处的增益（dB）；每个频率的三角函数只算一次。
List<double> biquadResponse(List<Biquad> sections, List<double> frequencies) {
  final out = List<double>.filled(frequencies.length, 0);
  if (sections.isEmpty) return out;
  for (var i = 0; i < frequencies.length; i++) {
    final t = _Trig.of(frequencies[i]);
    var sum = 0.0;
    for (final s in sections) {
      sum += _magnitude(s, t);
    }
    out[i] = sum;
  }
  return out;
}

/// 20 Hz–20 kHz 对数轴上的 [count] 个频率。
List<double> logFrequencies(int count, {double from = 20, double to = 20000}) =>
    [
      for (var i = 0; i < count; i++)
        from * math.pow(to / from, i / (count - 1)).toDouble(),
    ];

final class _Trig {
  const _Trig(this.c1, this.s1, this.c2, this.s2);
  final double c1, s1, c2, s2;

  static final _cache = <double, _Trig>{};

  static _Trig of(double hz) {
    if (_cache[hz] case final hit?) return hit;
    final w = 2 * math.pi * hz / filterSampleRate;
    final t = _Trig(math.cos(w), math.sin(w), math.cos(2 * w), math.sin(2 * w));
    // 取样网格是固定的几组频率；拖动中的任意频率不缓存太多。
    if (_cache.length > 1024) _cache.clear();
    return _cache[hz] = t;
  }
}

double _magnitude(Biquad s, _Trig t) {
  final (b0, b1, b2, a0, a1, a2) = s;
  final nr = b0 + b1 * t.c1 + b2 * t.c2, ni = -(b1 * t.s1 + b2 * t.s2);
  final dr = a0 + a1 * t.c1 + a2 * t.c2, di = -(a1 * t.s1 + a2 * t.s2);
  final num = nr * nr + ni * ni, den = dr * dr + di * di;
  if (num <= 0 || den <= 0) return -60;
  return (10 * math.log(num / den) / math.ln10).clamp(-60.0, 60.0);
}
