import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';

import 'equalizer_presets.dart';
import 'filter_response.dart';
import 'settings_controller.dart';

/// 原生一次最多接受的滤波器数。
const peqMaxFilters = 31;

/// 正在播放的参数均衡滤波器；图示模式下为空。
List<PlaybackParametricBand> parametricEqualizerBands(SettingsController s) =>
    s.flag('peqEnabled') ? peqBandsOf(s) : const [];

/// 存档里的参数滤波器，不论当前是否处于参数模式。
List<PlaybackParametricBand> peqBandsOf(SettingsController s) =>
    parseParametricEqualizer(s.text('peqBands')) ?? const [];

const peqTextLimit = 2048;

enum PeqInputProblem { length, count, fields, type, frequency, gain, quality }

/// 每行一个滤波器。编辑时复用播放侧的校验，按原文返回行号和错误字段的选区。
List<PlaybackParametricBand>? parseParametricEqualizer(
  String text, {
  void Function(PeqInputProblem problem, int line, int start, int end)?
  onInvalid,
}) {
  if (text.length > peqTextLimit) {
    onInvalid?.call(PeqInputProblem.length, 1, peqTextLimit, text.length);
    return null;
  }
  final bands = <PlaybackParametricBand>[];
  var offset = 0;
  for (final (index, raw) in text.split('\n').indexed) {
    final start = offset;
    offset += raw.length + 1;
    final line = raw.trim();
    if (line.isEmpty) continue;
    final fields = line.split(RegExp(r'\s+'));
    List<PlaybackParametricBand>? fail(PeqInputProblem problem, [int? field]) {
      if (onInvalid != null) {
        final token = field == null
            ? null
            : RegExp(r'\S+').allMatches(raw).elementAt(field);
        onInvalid(
          problem,
          index + 1,
          start + (token?.start ?? 0),
          start + (token?.end ?? raw.length),
        );
      }
      return null;
    }

    if (bands.length == peqMaxFilters) return fail(PeqInputProblem.count);
    if (fields.length != 4) return fail(PeqInputProblem.fields);
    final type = fields[0].toUpperCase();
    final frequency = double.tryParse(fields[1]);
    final gain = double.tryParse(fields[2]);
    final q = double.tryParse(fields[3]);
    if (!const {'PK', 'LS', 'HS'}.contains(type)) {
      return fail(PeqInputProblem.type, 0);
    }
    if (!_inRange(frequency, 20, 20000)) {
      return fail(PeqInputProblem.frequency, 1);
    }
    if (!_inRange(gain, -12, 12)) return fail(PeqInputProblem.gain, 2);
    if (!_inRange(q, .1, 12)) return fail(PeqInputProblem.quality, 3);
    bands.add((type: type, frequencyHz: frequency!, gainDb: gain!, q: q!));
  }
  return bands.isEmpty ? null : bands;
}

/// 写回存档用的文本，与 [parseParametricEqualizer] 互逆：频率取整赫兹，
/// 增益一位小数，Q 两位小数。
String formatParametricEqualizer(List<PlaybackParametricBand> bands) => [
  for (final b in bands)
    '${b.type} ${_trim(b.frequencyHz, 0)} ${_trim(b.gainDb, 1)} '
        '${_trim(b.q, 2)}',
].join('\n');

/// 按存档精度取整后的一段，拖动和输入都经过这里。
PlaybackParametricBand peqNormalize(PlaybackParametricBand b) => (
  type: b.type,
  frequencyHz: b.frequencyHz.clamp(20.0, 20000.0).roundToDouble(),
  gainDb: (b.gainDb.clamp(-eqMaxGain, eqMaxGain) * 10).roundToDouble() / 10,
  q: (b.q.clamp(.1, 12.0) * 100).roundToDouble() / 100,
);

void setPeqBands(SettingsController s, List<PlaybackParametricBand> bands) =>
    s.set('peqBands', formatParametricEqualizer(bands));

/// 在图示与参数之间切换。第一次进参数模式时，把当前图示曲线换成等效的
/// 十段峰值滤波器，声音不变；之后两边各自保留。
void setEqParametric(SettingsController s, bool parametric) {
  if (!parametric) {
    s.set('peqEnabled', false);
    return;
  }
  final saved = parseParametricEqualizer(s.text('peqBands'));
  s.setAll({
    'peqEnabled': true,
    if (saved == null)
      'peqBands': formatParametricEqualizer(graphicAsParametric(eqGains(s))),
  });
}

/// 图示均衡在原生层就是十个 Q=√2 的峰值滤波器；这里给出同一组滤波器。
/// 0 dB 的频段省略。
List<PlaybackParametricBand> graphicAsParametric(List<double> gains) => [
  for (final (i, g) in gains.indexed)
    if (g != 0)
      (
        type: 'PK',
        frequencyHz: eqBands[i].toDouble(),
        gainDb: g,
        q: math.sqrt2,
      ),
];

/// 各滤波器对应的原生滤波类型名。
String peqKind(String type) => switch (type) {
  'LS' => 'low_shelf',
  'HS' => 'high_shelf',
  _ => 'peak_dip',
};

List<Biquad> peqSections(PlaybackParametricBand b) => biquadSections(
  type: peqKind(b.type),
  frequency: b.frequencyHz,
  gain: b.gainDb,
  q: b.q,
);

/// 一组滤波器在 [frequencies] 上叠加的增益（dB，不含前级）。
List<double> peqResponse(
  List<PlaybackParametricBand> bands,
  List<double> frequencies,
) => biquadResponse([for (final b in bands) ...peqSections(b)], frequencies);

final _peakGrid = logFrequencies(240);

/// 叠加后最高的提升（dB），用于削波提示和前级建议；全是衰减时为 0。
/// 相邻频段一起提升时会高过任何一段自身的增益。
double peqPeakBoost(List<PlaybackParametricBand> bands) {
  if (bands.isEmpty) return 0;
  final freqs = [..._peakGrid, for (final b in bands) b.frequencyHz];
  final peak = peqResponse(bands, freqs).fold(0.0, math.max);
  // 只保留两位小数，免得 5.0000001 被取整成 5.5。
  return (peak * 100).floorToDouble() / 100;
}

/// 图示曲线实际叠加后的最高提升。
double eqResponsePeak(List<double> gains) =>
    peqPeakBoost(graphicAsParametric(gains));

/// 「56 Hz」「1.23 kHz」「12.5 kHz」。
String formatHz(double hz) {
  if (hz < 1000) return '${hz.round()} Hz';
  final k = hz / 1000;
  return '${_trim(k, k < 10 ? 2 : 1)} kHz';
}

/// 不带单位、能直接改的数值文本，用于输入框初值。
String peqPlain(double v, int digits) => _trim(v, digits);

String _trim(double v, int digits) {
  var s = v.toStringAsFixed(digits);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s == '-0' ? '0' : s;
}

bool _inRange(double? value, double min, double max) =>
    value != null && value >= min && value <= max;
