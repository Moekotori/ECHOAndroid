import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../plugins/plugin_appearance.dart';
import '../plugins/plugin_controller.dart';
import 'backdrops/aurora_backdrop.dart';
import 'lyric_text.dart';
import 'lyrics_backdrop.dart';
import 'lyrics_style.dart';
import 'lyrics_surface.dart';

PluginLyricsStyle? selectedPluginLyricsStyle(PluginController? controller) {
  final entry = controller?.activeAppearance(AppearanceKind.lyricsStyle);
  return entry == null
      ? null
      : PluginLyricsStyle._(
          entry.appearance.title,
          _AppearanceValues(entry, controller!),
        );
}

class _AppearanceValues {
  _AppearanceValues(this.entry, PluginController controller)
    : values = controller.values(entry.plugin);
  final AppearanceEntry entry;
  final Map<String, Object> values;

  Object? read(String key) =>
      PluginAppearance.resolve(entry.appearance.properties[key], values);
  Color? color(String key) => PluginAppearance.parseColor(read(key));
  bool flag(String key, {bool fallback = false}) =>
      read(key) as bool? ?? fallback;
  double number(String key, double fallback, double min, double max) =>
      ((read(key) as num?)?.toDouble() ?? fallback).clamp(min, max);
}

typedef _LyricsFormat = ({
  TextAlign align,
  double sizeScale,
  double spacing,
  double anchor,
  double padding,
  double dim,
  int currentWeight,
  int restWeight,
  bool cover,
  bool fade,
  bool accent,
});

class PluginLyricsStyle extends LyricsStyle {
  PluginLyricsStyle._(this.name, _AppearanceValues v)
    : backdrop = PluginLyricsBackdrop._read(v) ?? const AuroraBackdrop(),
      _format = (
        align: switch (v.read('align')) {
          'center' => TextAlign.center,
          'end' => TextAlign.end,
          _ => TextAlign.start,
        },
        sizeScale: v.number('sizeScale', 1, .75, 1.6),
        spacing: v.number('rowSpacing', 2.4, 1.25, 3.2),
        anchor: v.number('anchor', .4, .15, .75),
        padding: v.number('padding', 28, 0, 64),
        dim: v.number('dimOpacity', .42, .08, 1),
        currentWeight:
            (v.number('currentWeight', 700, 100, 900) / 100).round() - 1,
        restWeight: (v.number('restWeight', 500, 100, 900) / 100).round() - 1,
        cover: v.flag('lineOnCover'),
        fade: v.flag('edgeFade', fallback: true),
        accent: v.flag('accentCurrent'),
      );

  final _LyricsFormat _format;
  @override
  final String name;

  /// 声明了渐变或文字色时用插件自己的背景，否则用默认的流光。
  @override
  final LyricsBackdrop backdrop;
  @override
  bool get lineOnCover => _format.cover;
  @override
  double get anchor => _format.anchor;
  @override
  EdgeInsets get padding => EdgeInsets.symmetric(horizontal: _format.padding);
  @override
  Gradient? get edgeFade => _format.fade ? super.edgeFade : null;
  @override
  double rowExtent(double fontSize) =>
      fontSize * _format.sizeScale * _format.spacing;

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        fontSize: fontSize * _format.sizeScale,
        height: 1.15,
        fontWeight: FontWeight
            .values[current ? _format.currentWeight : _format.restWeight],
      );

  @override
  TextAlign get alternateAlign => _format.align;

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final align = switch (_format.align) {
      TextAlign.center => AlignmentDirectional.center,
      TextAlign.end => AlignmentDirectional.centerEnd,
      _ => AlignmentDirectional.centerStart,
    };
    final currentInk = _format.accent ? line.surface.accent : line.surface.ink;
    return Align(
      alignment: align,
      child: DefaultTextStyle.merge(
        textAlign: _format.align,
        style: lineTextStyle(line.fontSize, current: line.current).copyWith(
          color: line.current
              ? currentInk
              : line.surface.dim.withValues(
                  alpha: _format.dim / (1 + .16 * (line.offset.abs() - 1)),
                ),
        ),
        child: LyricText(line),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PluginLyricsStyle &&
      other.name == name &&
      other._format == _format &&
      other.backdrop == backdrop;
  @override
  int get hashCode => Object.hash(name, _format, backdrop);
}

/// 插件样式自带的纵向渐变背景。
class PluginLyricsBackdrop extends LyricsBackdrop {
  const PluginLyricsBackdrop._(
    this.start,
    this.end,
    this.ink,
    this.accent,
    this.coversPlayer,
  );

  /// 四种颜色都没声明时为 null，样式改用默认背景。
  static PluginLyricsBackdrop? _read(_AppearanceValues v) {
    final start = v.color('start'),
        end = v.color('end'),
        ink = v.color('ink'),
        accent = v.color('accent');
    if (start == null && end == null && ink == null && accent == null) {
      return null;
    }
    return PluginLyricsBackdrop._(
      start,
      end,
      ink,
      accent,
      v.flag('coversPlayer'),
    );
  }

  final Color? start, end, ink, accent;
  @override
  final bool coversPlayer;

  (Color, Color) _gradient(EchoColors colors) {
    final a = Color.alphaBlend(start ?? colors.bg, colors.bg);
    return (a, Color.alphaBlend(end ?? a, colors.bg));
  }

  @override
  Widget build(BuildContext context, LyricsBackdropScene scene) {
    final (a, b) = _gradient(scene.colors);
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [a, b],
          ),
        ),
      ),
    );
  }

  @override
  LyricsSurface surface(EchoColors colors, double hue) {
    final (a, b) = _gradient(colors);
    final mid = Color.lerp(a, b, .5)!;
    final base = ThemeData.estimateBrightnessForColor(mid) == Brightness.dark
        ? EchoColors.dark
        : EchoColors.light;
    final foreground = Color.alphaBlend(ink ?? base.fg, mid);
    final chrome = applyPluginPalette(base, {
      'background': mid,
      'foreground': foreground,
      'accent': ?accent,
    });
    return LyricsSurface(
      ink: foreground,
      dim: foreground,
      accent: chrome.tintInk(hue),
      chrome: chrome,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PluginLyricsBackdrop &&
      other.start == start &&
      other.end == end &&
      other.ink == ink &&
      other.accent == accent &&
      other.coversPlayer == coversPlayer;
  @override
  int get hashCode => Object.hash(start, end, ink, accent, coversPlayer);
}
