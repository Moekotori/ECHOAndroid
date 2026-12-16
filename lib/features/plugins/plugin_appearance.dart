import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import 'plugin_manifest.dart';

enum AppearanceKind {
  theme('themes', 'ui.theme'),
  lyricsStyle('lyricsStyles', 'ui.lyrics');

  const AppearanceKind(this.field, this.permission);
  final String field, permission;
}

/// Declarative appearance with optional references to the plugin's parameters.
class PluginAppearance {
  const PluginAppearance(this.id, this.title, this.kind, this.properties);
  final String id, title;
  final AppearanceKind kind;
  final Map<String, Object> properties;

  static const paletteFields = {
    'background',
    'surface',
    'surfaceHigh',
    'foreground',
    'secondary',
    'muted',
    'line',
    'glass',
    'accent',
  };

  static Map<AppearanceKind, List<PluginAppearance>> parse(
    Map<String, Object?> json,
    List<PluginSetting> settings,
  ) => Map.unmodifiable({
    for (final kind in AppearanceKind.values)
      kind: List<PluginAppearance>.unmodifiable(
        _read(kind, json[kind.field], settings),
      ),
  });

  static List<PluginAppearance> _read(
    AppearanceKind kind,
    Object? raw,
    List<PluginSetting> settings,
  ) {
    final ids = <String>{};
    return [
      for (final value in PluginManifest.list(raw, 12))
        _item(kind, PluginManifest.object(value), settings, ids),
    ];
  }

  static PluginAppearance _item(
    AppearanceKind kind,
    Map<String, Object?> json,
    List<PluginSetting> settings,
    Set<String> ids,
  ) {
    final id = PluginManifest.identifier(json['id']);
    if (!ids.add(id)) throw const FormatException('Duplicate appearance ID');
    final result = <String, Object>{};

    void field(String key, String type, bool Function(Object) valid) {
      final value = json[key];
      if (value == null) return;
      if (value is Map) {
        final ref = PluginManifest.object(value);
        if (ref.length != 1 ||
            !settings.any((f) => f.key == ref['setting'] && f.type == type)) {
          throw FormatException('Invalid parameter binding for $key');
        }
        result[key] = (setting: ref['setting'] as String);
      } else if (valid(value)) {
        result[key] = value;
      } else {
        throw FormatException('Invalid appearance property $key');
      }
    }

    void color(String key) => field(key, 'color', (v) => parseColor(v) != null);
    void number(String key, double min, double max) =>
        field(key, 'slider', (v) => v is num && v >= min && v <= max);
    switch (kind) {
      case AppearanceKind.theme:
        for (final mode in ['light', 'dark']) {
          final palette = PluginManifest.object(json[mode] ?? {});
          final fields = <String, Object>{};
          for (final entry in palette.entries) {
            if (!paletteFields.contains(entry.key)) {
              throw FormatException('Unknown palette property ${entry.key}');
            }
            // Palette properties share the same validator as backdrop colors.
            final value = entry.value;
            if (value is Map) {
              final ref = PluginManifest.object(value);
              if (ref.length != 1 ||
                  !settings.any(
                    (s) => s.key == ref['setting'] && s.type == 'color',
                  )) {
                throw FormatException('Invalid palette parameter ${entry.key}');
              }
              fields[entry.key] = (setting: ref['setting'] as String);
            } else if (value != null && parseColor(value) != null) {
              fields[entry.key] = value;
            } else {
              throw FormatException('Invalid palette color ${entry.key}');
            }
          }
          result[mode] = Map<String, Object>.unmodifiable(fields);
        }
      case AppearanceKind.lyricsStyle:
        field(
          'align',
          'choice',
          (v) => const {'start', 'center', 'end'}.contains(v),
        );
        field('lineOnCover', 'toggle', (v) => v is bool);
        field('edgeFade', 'toggle', (v) => v is bool);
        field('accentCurrent', 'toggle', (v) => v is bool);
        number('sizeScale', .75, 1.6);
        number('rowSpacing', 1.25, 3.2);
        number('anchor', .15, .75);
        number('padding', 0, 64);
        number('dimOpacity', .08, 1);
        number('currentWeight', 100, 900);
        number('restWeight', 100, 900);
        // 样式自带的背景：纵向渐变、文字色和强调色。
        color('start');
        color('end');
        color('ink');
        color('accent');
        field('coversPlayer', 'toggle', (v) => v is bool);
    }
    return PluginAppearance(
      id,
      PluginManifest.label(json['title'], 80),
      kind,
      Map.unmodifiable(result),
    );
  }

  static Object? resolve(Object? raw, Map<String, Object> values) =>
      raw is ({String setting}) ? values[raw.setting] : raw;

  static Color? parseColor(Object? value) {
    if (value is! String ||
        !RegExp(r'^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$').hasMatch(value)) {
      return null;
    }
    final hex = value.substring(1);
    return Color(
      int.parse(
        hex.length == 6
            ? 'FF$hex'
            : '${hex.substring(6)}${hex.substring(0, 6)}',
        radix: 16,
      ),
    );
  }

  Map<String, Color> palette(
    Brightness brightness,
    Map<String, Object> values,
  ) {
    final fields = properties[brightness.name] as Map<String, Object>;
    return {
      for (final entry in fields.entries)
        entry.key: ?parseColor(resolve(entry.value, values)),
    };
  }
}

EchoColors applyPluginPalette(EchoColors base, Map<String, Color> palette) {
  Color opaque(String key, Color fallback) =>
      Color.alphaBlend(palette[key] ?? fallback, fallback);
  final background = opaque('background', base.bg);
  return EchoColors(
    brightness: base.brightness,
    bg: background,
    surface: opaque('surface', base.surface),
    surfaceHigh: opaque('surfaceHigh', base.surfaceHigh),
    fg: opaque('foreground', base.fg),
    fg2: opaque('secondary', base.fg2),
    fg3: opaque('muted', base.fg3),
    line: palette['line'] ?? base.line,
    hair: palette['line'] ?? base.hair,
    glass: palette['glass'] ?? base.glass,
    glassLine: palette['line'] ?? base.glassLine,
    dockShadow: base.dockShadow,
    accent: palette.containsKey('accent') ? opaque('accent', base.fg) : null,
  );
}
