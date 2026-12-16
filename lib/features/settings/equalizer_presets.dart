import 'dart:convert';

import '../../l10n/localization.dart';
import 'settings_controller.dart';
import 'portable_equalizer_presets.dart';

/// 十段图示均衡器的中心频率（Hz）。增益存在设置键 `eq0`…`eq9`，单位 dB。
const eqBands = <int>[31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

const eqMaxGain = 12.0;

String eqBandKey(int i) => 'eq$i';

String eqBandLabel(int hz) => hz >= 1000 ? '${hz ~/ 1000}k' : '$hz';

/// 手动拖动后的曲线。离开时暂存在 `eqCustom0`…`eqCustom9`，可从预设库找回。
const eqCustom = '自定义';

/// 用户保存的预设以 `user:` 加名称作 ID，名称即显示名。
const eqUserPrefix = 'user:';

enum EqCategory { style, target, scene, mine }

/// 一个内置或用户预设。[target] 为目标曲线的十段近似。
class EqPreset {
  const EqPreset(this.id, this.category, this.gains, {this.target = false});
  final String id;
  final EqCategory category;
  final List<double> gains;
  final bool target;

  bool get isUser => id.startsWith(eqUserPrefix);
}

/// 内置预设。旧版的七个保留原有 ID，存档里的选择继续有效。
const eqBuiltinPresets = <EqPreset>[
  EqPreset('平直', EqCategory.style, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqPreset('低音增强', EqCategory.style, [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
  EqPreset('高音增强', EqCategory.style, [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
  EqPreset('人声', EqCategory.style, [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1]),
  EqPreset('摇滚', EqCategory.style, [5, 4, 2, -1, -2, -1, 1, 3, 4, 5]),
  EqPreset('电子', EqCategory.style, [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
  EqPreset('古典', EqCategory.style, [4, 3, 2, 0, -1, -1, 0, 2, 3, 4]),
  EqPreset('jazz', EqCategory.style, [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
  EqPreset('pop', EqCategory.style, [-1, 1, 3, 4, 2, 0, -1, -1, 0, 1]),
  EqPreset('acoustic', EqCategory.style, [3, 3, 2, 1, 1, 1, 2, 2, 2, 1]),
  EqPreset('harmanOe2018', EqCategory.target, [
    6, 5.5, 4, 1.5, 0, 0, -.5, -1, -2, -3, //
  ], target: true),
  EqPreset('harmanIe2019', EqCategory.target, [
    8, 7, 5, 2, 0, 0, 1, .5, -2, -4, //
  ], target: true),
  EqPreset('harmanHalfBass', EqCategory.target, [
    3, 2.5, 2, .5, 0, 0, -.5, -1, -2, -3, //
  ], target: true),
  EqPreset('diffuseField', EqCategory.target, [
    0, 0, 0, 0, 0, 0, 1, 2, 0, -2, //
  ], target: true),
  EqPreset('freeField', EqCategory.target, [
    0, 0, 0, 0, 0, .5, 1.5, 1, -1, -3, //
  ], target: true),
  EqPreset('lateNight', EqCategory.scene, [6, 4, 2, 0, 0, 0, 0, 1, 3, 4]),
  EqPreset('podcast', EqCategory.scene, [-6, -4, -2, 0, 1, 2, 3, 2, 0, -2]),
  EqPreset('phoneSpeaker', EqCategory.scene, [-4, -3, 0, 2, 1, 0, 1, 2, 1, 0]),
  EqPreset('car', EqCategory.scene, [3, 3, 1, -1, -1, 0, 1, 2, 2, 1]),
];

/// 旧调用方按名称取内置增益。
final eqPresets = <String, List<double>>{
  for (final p in eqBuiltinPresets) p.id: p.gains,
};

List<double> eqGains(SettingsController s) => [
  for (var i = 0; i < eqBands.length; i++) s.number(eqBandKey(i)),
];

List<double> eqCustomGains(SettingsController s) => [
  for (var i = 0; i < eqBands.length; i++) s.number('eqCustom$i'),
];

/// 用户预设，按保存时间倒序。存档是 `[{"name":…,"gains":[…]}]`。
List<EqPreset> eqUserPresets(SettingsController s) {
  try {
    final list = jsonDecode(s.text('eqUserPresets'));
    if (list is! List) return const [];
    return [
      for (final e in list)
        if (e case {'name': final String name, 'gains': final List<Object?> g}
            when name.isNotEmpty &&
                g.length == eqBands.length &&
                g.every((v) => v is num))
          EqPreset('$eqUserPrefix$name', EqCategory.mine, [
            for (final v in g)
              (v! as num).toDouble().clamp(-eqMaxGain, eqMaxGain),
          ]),
    ];
  } on FormatException {
    return const [];
  }
}

String _encodeUser(List<EqPreset> list) => jsonEncode([
  for (final p in list)
    {'name': p.id.substring(eqUserPrefix.length), 'gains': p.gains},
]);

/// 能在预设库里找到的全部预设；有暂存的手动曲线时附在「我的」最前。
List<EqPreset> eqLibrary(SettingsController s) => [
  ...eqBuiltinPresets,
  if (s.flag('eqHasCustom') || s.text('eqPreset') == eqCustom)
    EqPreset(eqCustom, EqCategory.mine, eqCustomGains(s)),
  ...eqUserPresets(s),
];

EqPreset? eqPresetById(SettingsController s, String id) {
  for (final p in eqLibrary(s)) {
    if (p.id == id) return p;
  }
  return null;
}

/// 最近用过的预设 ID，最新的在前，最多六个。
List<String> eqRecent(SettingsController s) {
  try {
    final list = jsonDecode(s.text('eqRecent'));
    if (list is List) return [...list.whereType<String>()];
  } on FormatException {
    // 坏存档按没有记录处理。
  }
  return const [];
}

String equalizerPresetLabel(AppLocalizations l10n, String id) => switch (id) {
  eqCustom => l10n.customPreset,
  '平直' => l10n.flatPreset,
  '低音增强' => l10n.bassBoostPreset,
  '人声' => l10n.vocals,
  '高音增强' => l10n.trebleBoostPreset,
  '古典' => l10n.classicalPreset,
  '摇滚' => l10n.rockPreset,
  '电子' => l10n.electronicPreset,
  'jazz' => l10n.eqPresetJazz,
  'pop' => l10n.eqPresetPop,
  'acoustic' => l10n.eqPresetAcoustic,
  'harmanOe2018' => l10n.eqPresetHarmanOe2018,
  'harmanIe2019' => l10n.eqPresetHarmanIe2019,
  'harmanHalfBass' => l10n.eqPresetHarmanHalfBass,
  'diffuseField' => l10n.eqPresetDiffuseField,
  'freeField' => l10n.eqPresetFreeField,
  'lateNight' => l10n.eqPresetLateNight,
  'podcast' => l10n.eqPresetPodcast,
  'phoneSpeaker' => l10n.eqPresetPhoneSpeaker,
  'car' => l10n.eqPresetCar,
  _ when id.startsWith(eqUserPrefix) => id.substring(eqUserPrefix.length),
  _ => id,
};

/// 预设下方的一句说明。
String equalizerPresetDetail(AppLocalizations l10n, String id) => switch (id) {
  '平直' => l10n.eqDetailFlat,
  '低音增强' => l10n.eqDetailBassBoost,
  '高音增强' => l10n.eqDetailTrebleBoost,
  '人声' => l10n.eqDetailVocals,
  '摇滚' => l10n.eqDetailRock,
  '电子' => l10n.eqDetailElectronic,
  '古典' => l10n.eqDetailClassical,
  'jazz' => l10n.eqDetailJazz,
  'pop' => l10n.eqDetailPop,
  'acoustic' => l10n.eqDetailAcoustic,
  'harmanOe2018' => 'Harman OE 2018',
  'harmanIe2019' => 'Harman IE 2019',
  'harmanHalfBass' => l10n.eqDetailHarmanHalfBass,
  'diffuseField' => 'Diffuse Field',
  'freeField' => 'Free Field',
  'lateNight' => l10n.eqDetailLateNight,
  'podcast' => l10n.eqDetailPodcast,
  'phoneSpeaker' => l10n.eqDetailPhoneSpeaker,
  'car' => l10n.eqDetailCar,
  eqCustom => l10n.eqDetailLastCustom,
  _ => l10n.eqDetailUser,
};

String equalizerCategoryLabel(AppLocalizations l10n, EqCategory c) =>
    switch (c) {
      EqCategory.style => l10n.eqCategoryStyle,
      EqCategory.target => l10n.eqCategoryTarget,
      EqCategory.scene => l10n.eqCategoryScene,
      EqCategory.mine => l10n.eqCategoryMine,
    };

void resetEqualizer(SettingsController s) =>
    applyEqPreset(s, '平直', resetPreamp: true);

/// 切到预设：写入十段增益，记入最近使用。离开手动曲线时先暂存它。
void applyEqPreset(
  SettingsController s,
  String id, {
  bool resetPreamp = false,
}) {
  final preset = eqPresetById(s, id);
  if (preset == null) return;
  final gains = preset.gains;
  s.setAll({
    if (s.text('eqPreset') == eqCustom) ...{
      'eqHasCustom': true,
      for (var i = 0; i < eqBands.length; i++)
        'eqCustom$i': s.number(eqBandKey(i)),
    },
    for (var i = 0; i < gains.length; i++) eqBandKey(i): gains[i],
    'eqPreset': id,
    'eqPortableActive': '',
    if (id != eqCustom) 'eqBase': id,
    'eqRecent': jsonEncode(
      [id, ...eqRecent(s).where((e) => e != id)].take(6).toList(),
    ),
    if (resetPreamp) 'eqPreamp': 0.0,
  });
}

/// 调一段增益。曲线和某个预设完全一致时回到该预设，否则变为「自定义」。
void setEqBand(SettingsController s, int band, double gain) {
  final gains = eqGains(s)..[band] = gain;
  String match = eqCustom;
  for (final p in eqLibrary(s)) {
    if (p.id != eqCustom && _same(p.gains, gains)) {
      match = p.id;
      break;
    }
  }
  s.setAll({
    eqBandKey(band): gain,
    'eqPreset': match,
    if (match == eqCustom) ...{
      'eqHasCustom': true,
      for (var j = 0; j < gains.length; j++) 'eqCustom$j': gains[j],
    },
  });
}

/// 把当前曲线存为用户预设并选中。同名覆盖。
void saveEqUserPreset(SettingsController s, String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return;
  final id = '$eqUserPrefix$trimmed';
  final gains = eqGains(s);
  s.setAll({
    'eqUserPresets': _encodeUser([
      EqPreset(id, EqCategory.mine, gains),
      ...eqUserPresets(s).where((p) => p.id != id),
    ]),
    'eqPreset': id,
    'eqBase': id,
    'eqRecent': jsonEncode(
      [id, ...eqRecent(s).where((e) => e != id)].take(6).toList(),
    ),
  });
}

/// 删除用户预设。正在使用时曲线保留，标为「自定义」。
void deleteEqUserPreset(SettingsController s, String id) {
  s.setAll({
    'eqUserPresets': _encodeUser(
      eqUserPresets(s).where((p) => p.id != id).toList(),
    ),
    'eqRecent': jsonEncode(eqRecent(s).where((e) => e != id).toList()),
    if (s.text('eqPreset') == id) ...{
      'eqPreset': eqCustom,
      'eqHasCustom': true,
      for (var i = 0; i < eqBands.length; i++)
        'eqCustom$i': s.number(eqBandKey(i)),
    },
  });
}

/// 曲线最高处的提升量；各段为窄带峰值滤波，互不叠加。
double eqPeakBoost(List<double> gains) =>
    gains.fold(0.0, (m, g) => g > m ? g : m);

/// 防削波建议的前级增益，按 0.5 dB 取整。
double eqSuggestedPreamp(List<double> gains) =>
    -(eqPeakBoost(gains) * 2).ceil() / 2;

bool _same(List<double> a, List<double> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 「+3.5 dB」「0 dB」「−2 dB」。
String activeEqualizerLabel(SettingsController s, AppLocalizations l10n) =>
    activePortableEq(s)?['name'] as String? ??
    equalizerPresetLabel(l10n, s.text('eqPreset'));

String formatGain(double v) {
  if (v.abs() < .05) return '0 dB';
  return '${formatGainNumber(v)} dB';
}

/// 不带单位的「+3.5」「0」「−2」。
String formatGainNumber(double v) {
  if (v.abs() < .05) return '0';
  final a = v.abs();
  final n = a.toStringAsFixed(a % 1 == 0 ? 0 : 1);
  return '${v > 0 ? '+' : '−'}$n';
}

/// 声道平衡 −1（全左）到 1（全右），显示成「居中」「左 20」「右 35」。
String formatBalance(double v, AppLocalizations l10n) {
  final n = (v.abs() * 100).round();
  if (n == 0) return l10n.centered;
  return v < 0 ? l10n.balanceLeft(n) : l10n.balanceRight(n);
}
