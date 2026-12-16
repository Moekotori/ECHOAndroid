import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show immutable;

import '../../l10n/localization.dart';
import '../settings/playback_dsp_settings.dart';
import '../settings/settings_controller.dart';

/// 选中的一份测量，连同它所属的品牌、型号和类别。
///
/// 存进「最近使用」，以后不查目录也能重新应用，断网时 OPRA 的选择也能切回来。
@immutable
final class HeadphonePick {
  const HeadphonePick({
    required this.brand,
    required this.product,
    required this.preset,
    this.subtype,
  });

  factory HeadphonePick.of(HeadphoneProduct product, HeadphonePreset preset) =>
      HeadphonePick(
        brand: product.brand,
        product: product.name,
        subtype: product.subtype,
        preset: preset,
      );

  final String brand, product;
  final String? subtype;
  final HeadphonePreset preset;

  HeadphoneCatalogSource get source => preset.source;

  Map<String, Object?> toJson() => {
    'brand': brand,
    'product': product,
    'subtype': subtype,
    'source': preset.source.id,
    'id': preset.id,
    'model': preset.model,
    'author': preset.author,
    'details': preset.details,
    'sourceUrl': preset.sourceUrl,
    'preampDb': preset.preampDb,
    'filterCount': preset.filterCount,
    'configuration': preset.configuration,
  };

  static HeadphonePick? fromJson(Object? json) {
    if (json case {
      'brand': final String brand,
      'product': final String product,
      'source': final String source,
      'id': final String id,
      'model': final String model,
      'author': final String author,
      'preampDb': final num preamp,
      'filterCount': final int filterCount,
      'configuration': final String configuration,
    }) {
      final catalog = HeadphoneCatalogSource.values
          .where((s) => s.id == source)
          .firstOrNull;
      if (catalog == null || configuration.isEmpty) return null;
      final map = json as Map;
      return HeadphonePick(
        brand: brand,
        product: product,
        subtype: map['subtype'] as String?,
        preset: HeadphonePreset(
          source: catalog,
          id: id,
          model: model,
          author: author,
          details: map['details'] as String?,
          sourceUrl: map['sourceUrl'] as String?,
          preampDb: preamp.toDouble(),
          filterCount: filterCount,
          configuration: configuration,
        ),
      );
    }
    return null;
  }
}

const _recentLimit = 6;

/// 最近应用过的测量，最新的在前。
List<HeadphonePick> headphoneRecent(SettingsController s) {
  try {
    final list = jsonDecode(s.text('headphoneRecent'));
    if (list is! List) return const [];
    return [for (final item in list) ?HeadphonePick.fromJson(item)];
  } on FormatException {
    return const [];
  }
}

/// 当前保存的测量（开关关着时也返回）；旧版内置预设没有完整信息时为 null。
HeadphonePick? currentHeadphonePick(SettingsController s) {
  final id = s.text('headphonePresetId');
  if (id.isEmpty || s.text('headphoneConfiguration').isEmpty) return null;
  for (final pick in headphoneRecent(s)) {
    if (pick.preset.id == id) return pick;
  }
  return null;
}

/// 应用一份测量并开启校正，一次写入，同时记进最近使用。
void applyHeadphonePick(SettingsController s, HeadphonePick pick) {
  final recent = [
    pick,
    ...headphoneRecent(s).where((p) => p.preset.id != pick.preset.id),
  ].take(_recentLimit);
  s.setAll({
    ...headphonePresetValues(pick.preset),
    'headphoneRecent': jsonEncode([for (final p in recent) p.toJson()]),
  });
}

/// 耳机类别：目录里的英文类别归成三类，认不出的不显示。
enum HeadphoneKind { overEar, inEar, earbud }

HeadphoneKind? headphoneKind(String? subtype) {
  final s = subtype?.toLowerCase() ?? '';
  if (s.contains('bud')) return HeadphoneKind.earbud;
  if (s.contains('in-ear') || s.contains('in_ear') || s.contains('iem')) {
    return HeadphoneKind.inEar;
  }
  if (s.contains('over') || s.contains('on-ear') || s.contains('circum')) {
    return HeadphoneKind.overEar;
  }
  return null;
}

String headphoneKindLabel(AppLocalizations l10n, HeadphoneKind kind) =>
    switch (kind) {
      HeadphoneKind.overEar => l10n.hpSubOverEar,
      HeadphoneKind.inEar => l10n.hpSubInEar,
      HeadphoneKind.earbud => l10n.hpSubEarbud,
    };

/// 「−6.4 dB」。
String formatDb(double v) {
  final a = v.abs();
  if (a < .05) return '0 dB';
  return '${v > 0 ? '+' : '−'}${a.toStringAsFixed(1)} dB';
}

/// 「26 Hz」「1.25 kHz」「12 kHz」。
String formatHz(double hz) {
  if (hz < 1000) return '${hz.round()} Hz';
  final k = hz / 1000;
  final text = k >= 10 ? k.toStringAsFixed(1) : k.toStringAsFixed(2);
  return '${text.replaceFirst(RegExp(r'\.?0+$'), '')} kHz';
}
