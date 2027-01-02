import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'lyrics_style.dart';
import 'lyrics_font.dart';
import 'word_effect.dart';

typedef LyricTextLayout = ({
  TextScaler scaler,
  TextDirection direction,
  ui.Locale? locale,
  ui.TextHeightBehavior? heightBehavior,
  TextStyle overrides,
});

/// Keep measured row heights and custom glyphs in step with Flutter's Text.
LyricTextLayout lyricTextLayout(BuildContext context) => (
  scaler: MediaQuery.textScalerOf(context),
  direction: Directionality.of(context),
  locale: Localizations.maybeLocaleOf(context),
  heightBehavior:
      DefaultTextStyle.of(context).textHeightBehavior ??
      DefaultTextHeightBehavior.maybeOf(context),
  overrides: TextStyle(
    fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
    height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
    letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
    wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
  ),
);

/// 一行歌词的文字，样式在 `buildLine` 里用它代替 `Text`。
///
/// 字体、字号和颜色取自外层 `DefaultTextStyle`，所以样式原有的
/// `AnimatedDefaultTextStyle` 照常生效。当前行带逐字时间时按 [WordEffect] 逐字绘制：
/// 未唱部分降低不透明度，唱到的字按效果点亮，拖长的尾音另加光晕。
/// 逐字推进只重绘这一行，不重建、不重新排版。
class LyricText extends StatelessWidget {
  const LyricText(this.line, {super.key, this.restOpacity = .32});

  final LyricLineState line;

  /// 未唱部分相对已唱部分的不透明度。
  final double restOpacity;

  @override
  Widget build(BuildContext context) {
    final sweep = line.sweep;
    final base = DefaultTextStyle.of(context);
    final align = line.centered ? TextAlign.center : base.textAlign;
    final style = lyricsFontStyle(context, base.style);
    if (sweep == null) {
      return Text(
        line.text,
        textAlign: align,
        style: style == base.style ? null : style,
        maxLines: line.singleLine ? 1 : null,
        softWrap: true,
        overflow: line.singleLine
            ? TextOverflow.ellipsis
            : TextOverflow.visible,
      );
    }
    return Semantics(
      label: line.text,
      child: RepaintBoundary(
        child: _GlyphText(
          text: line.text,
          style: style,
          textAlign: align ?? TextAlign.start,
          layout: lyricTextLayout(context),
          singleLine: line.singleLine,
          restOpacity: restOpacity,
          sung: sweep,
          effect: line.effect,
          holds: line.holds,
          accent: line.surface.accent,
        ),
      ),
    );
  }
}

class _GlyphText extends LeafRenderObjectWidget {
  const _GlyphText({
    required this.text,
    required this.style,
    required this.textAlign,
    required this.layout,
    required this.singleLine,
    required this.restOpacity,
    required this.sung,
    required this.effect,
    required this.holds,
    required this.accent,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final LyricTextLayout layout;
  final bool singleLine;
  final double restOpacity;
  final ValueListenable<double> sung;
  final WordEffect effect;
  final Set<int> holds;
  final Color accent;

  @override
  RenderLyricGlyphs createRenderObject(BuildContext context) =>
      RenderLyricGlyphs(
        text: text,
        style: style,
        textAlign: textAlign,
        layout: layout,
        singleLine: singleLine,
        restOpacity: restOpacity,
        sung: sung,
        effect: effect,
        holds: holds,
        accent: accent,
      );

  @override
  void updateRenderObject(BuildContext context, RenderLyricGlyphs render) {
    render
      ..text = text
      ..style = style
      ..textAlign = textAlign
      ..textLayout = layout
      ..singleLine = singleLine
      ..restOpacity = restOpacity
      ..sung = sung
      ..effect = effect
      ..holds = holds
      ..accent = accent;
  }
}

/// 一个字（字素簇）：在整行里的位置，以及点亮、未唱两种颜色的单字排版。
class _Glyph {
  _Glyph(this.start, this.length, this.left, this.dy, this.lit, this.rest);

  /// 在整行文字里的 UTF-16 下标与长度，和 `LyricLine.sungChars` 同一单位。
  final int start, length;

  /// 相对整行左上角的横坐标；[dy] 让单字基线对齐整行基线。
  final double left, dy;
  final TextPainter lit, rest;

  Size get size => lit.size;
}

typedef _GlyphKey = ({
  String text,
  TextStyle style,
  TextDirection direction,
  TextScaler scaler,
  ui.Locale? locale,
  ui.TextHeightBehavior? heightBehavior,
});

class _CachedGlyph {
  _CachedGlyph(this.painter, this.baseline);

  final TextPainter painter;
  final double baseline;
  int refs = 0;
  bool evicted = false;

  void release() {
    refs--;
    if (evicted && refs <= 0) painter.dispose();
  }
}

/// 跨歌词行复用已排版的单字 [TextPainter] 与基线，避免每次换行同步重排上百个单字导致 UI 掉帧。
abstract final class _SharedGlyphCache {
  static const _capacity = 1024;
  static final _entries = <_GlyphKey, _CachedGlyph>{};
  static bool _listeningFonts = false;

  static void _ensureFontListener() {
    if (_listeningFonts) return;
    _listeningFonts = true;
    PaintingBinding.instance.systemFonts.addListener(clear);
  }

  static _CachedGlyph acquire(_GlyphKey key, {double? knownBaseline}) {
    _ensureFontListener();
    final hit = _entries.remove(key);
    if (hit != null) {
      _entries[key] = hit;
      hit.refs++;
      return hit;
    }
    final painter = TextPainter(
      text: TextSpan(text: key.text, style: key.style),
      textDirection: key.direction,
      textScaler: key.scaler,
      locale: key.locale,
      textHeightBehavior: key.heightBehavior,
    )..layout();
    final baseline =
        knownBaseline ??
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    final entry = _CachedGlyph(painter, baseline)..refs = 1;
    _entries[key] = entry;
    while (_entries.length > _capacity) {
      final oldestKey = _entries.keys.first;
      final oldest = _entries.remove(oldestKey)!;
      oldest.evicted = true;
      if (oldest.refs <= 0) oldest.painter.dispose();
    }
    return entry;
  }

  static void clear() {
    if (_entries.isEmpty) return;
    for (final entry in _entries.values) {
      entry.evicted = true;
      if (entry.refs <= 0) entry.painter.dispose();
    }
    _entries.clear();
  }
}

/// 按段落换行，将逐字效果绘制在各自的视觉行上。
///
/// 每个字单独排版、单独变换。预览限制为单行时，省略行用整行柔边扫光。
@visibleForTesting
class RenderLyricGlyphs extends RenderBox {
  RenderLyricGlyphs({
    required String text,
    required TextStyle style,
    required TextAlign textAlign,
    required LyricTextLayout layout,
    required bool singleLine,
    required double restOpacity,
    required ValueListenable<double> sung,
    required WordEffect effect,
    required Set<int> holds,
    required Color accent,
  }) : _text = text,
       _style = style,
       _textAlign = textAlign,
       _textLayout = layout,
       _singleLine = singleLine,
       _restOpacity = restOpacity,
       _sung = sung,
       _effect = effect,
       _holds = holds,
       _accent = accent;

  final _lit = TextPainter();
  TextPainter? _rest;
  // Baselines and positions belong to occurrences. Identical glyphs share the
  // shaped text across width-only reflows and across consecutive lyric lines.
  final _painters = <(String, Color), _CachedGlyph>{};
  @visibleForTesting
  int get debugGlyphPainterCount => _painters.length;
  List<List<_Glyph>>? _glyphRows;
  bool _dirty = true;
  double? _glyphWidth;

  String _text;
  set text(String v) {
    if (v == _text) return;
    _text = v;
    _invalidate();
  }

  TextStyle _style;
  set style(TextStyle v) {
    if (v == _style) return;
    _style = v;
    _invalidate();
  }

  TextAlign _textAlign;
  set textAlign(TextAlign v) {
    if (v == _textAlign) return;
    _textAlign = v;
    _invalidate();
  }

  LyricTextLayout _textLayout;
  set textLayout(LyricTextLayout value) {
    if (value == _textLayout) return;
    _textLayout = value;
    _invalidate();
  }

  bool _singleLine;
  set singleLine(bool value) {
    if (value == _singleLine) return;
    _singleLine = value;
    _invalidate();
  }

  double _restOpacity;
  set restOpacity(double v) {
    if (v == _restOpacity) return;
    _restOpacity = v;
    _invalidate();
  }

  WordEffect _effect;
  set effect(WordEffect v) {
    if (v == _effect) return;
    final recolor = _effect == WordEffect.aurora || v == WordEffect.aurora;
    _effect = v;
    // 只有晕彩的点亮色与其他效果不同。
    if (recolor) {
      _invalidate();
    } else {
      markNeedsPaint();
    }
  }

  Set<int> _holds;
  set holds(Set<int> v) {
    if (setEquals(v, _holds)) return;
    _holds = v;
    markNeedsPaint();
  }

  Color _accent;
  set accent(Color v) {
    if (v == _accent) return;
    _accent = v;
    if (_effect == WordEffect.aurora) _invalidate();
    markNeedsPaint();
  }

  ValueListenable<double> _sung;
  set sung(ValueListenable<double> v) {
    if (v == _sung) return;
    if (attached) {
      _sung.removeListener(markNeedsPaint);
      v.addListener(markNeedsPaint);
    }
    _sung = v;
    markNeedsPaint();
  }

  void _invalidate() {
    _dirty = true;
    markNeedsLayout();
  }

  Color get _color => _style.color ?? const Color(0xFF000000);

  TextStyle get _effectiveStyle => _style.merge(_textLayout.overrides);

  TextStyle _restStyle(TextStyle style) =>
      style.copyWith(color: _color.withValues(alpha: _color.a * _restOpacity));

  double get _fontSize => _textLayout.scaler.scale(_style.fontSize ?? 14);

  void _prepare(double maxWidth) {
    if (_dirty) {
      _disposeGlyphs();
      _configurePainter(_lit, _effectiveStyle);
    }
    final minWidth = _textAlign == TextAlign.center && maxWidth.isFinite
        ? maxWidth
        : 0.0;
    _lit.layout(minWidth: minWidth, maxWidth: maxWidth);
    if (_dirty || _glyphWidth != maxWidth) {
      if (_lit.didExceedMaxLines) {
        _disposeGlyphs();
        final rest = _rest ??= TextPainter();
        _configurePainter(rest, _restStyle(_effectiveStyle));
        rest.layout(minWidth: minWidth, maxWidth: maxWidth);
      } else {
        _rest?.dispose();
        _rest = null;
        _buildGlyphs();
      }
      _glyphWidth = maxWidth;
    }
    _dirty = false;
  }

  void _configurePainter(TextPainter painter, TextStyle style) {
    painter
      ..text = TextSpan(text: _text, style: style)
      ..textAlign = _textAlign
      ..textDirection = _textLayout.direction
      ..textScaler = _textLayout.scaler
      ..locale = _textLayout.locale
      ..textHeightBehavior = _textLayout.heightBehavior
      ..maxLines = _singleLine ? 1 : null
      ..ellipsis = _singleLine ? '…' : null;
  }

  void _buildGlyphs() {
    final metrics = _lit.computeLineMetrics();
    final chars = _text.characters;
    final style = _effectiveStyle;
    final resting = _color.withValues(alpha: _color.a * _restOpacity);
    final gradient = _effect == WordEffect.aurora ? _auroraColors() : null;
    final steps = gradient == null ? 0 : chars.length - 1;
    // 晕彩渐变量化到 16 档（色相步进 ~3.2°），肉眼不可辨且大幅提高跨行单字排版缓存命中率。
    const auroraBuckets = 15;
    final auroraPalette = gradient == null
        ? null
        : List<(Color, TextStyle)>.generate(auroraBuckets + 1, (k) {
            final color = Color.lerp(
              gradient.$1,
              gradient.$2,
              k / auroraBuckets,
            )!;
            return (color, style.copyWith(color: color));
          });
    final litBaseStyle = gradient == null ? style.copyWith(color: _color) : null;
    final restStyle = style.copyWith(color: resting);
    _CachedGlyph single(
      String c,
      Color color,
      TextStyle glyphStyle, {
      double? knownBaseline,
    }) => _painters.putIfAbsent(
      (c, color),
      () => _SharedGlyphCache.acquire(
        (
          text: c,
          style: glyphStyle,
          direction: _textLayout.direction,
          scaler: _textLayout.scaler,
          locale: _textLayout.locale,
          heightBehavior: _textLayout.heightBehavior,
        ),
        knownBaseline: knownBaseline,
      ),
    );
    final rows = List.generate(metrics.length, (_) => <_Glyph>[]);
    var row = 0;
    var start = 0;
    var i = 0;
    for (final c in chars) {
      final boxes = c.trim().isEmpty
          ? null
          : _lit.getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: start + c.length),
            );
      if (boxes != null && boxes.isNotEmpty) {
        final box = boxes.first;
        final middle = (box.top + box.bottom) / 2;
        while (row + 1 < metrics.length &&
            middle >= metrics[row].baseline + metrics[row].descent) {
          row++;
        }
        final rest = single(c, resting, restStyle);
        final (Color litColor, TextStyle litStyle) = auroraPalette != null
            ? auroraPalette[steps > 0 ? (i * auroraBuckets / steps).round() : 0]
            : (_color, litBaseStyle!);
        final lit = single(
          c,
          litColor,
          litStyle,
          knownBaseline: rest.baseline,
        );
        final dy = metrics[row].baseline - rest.baseline;
        rows[row].add(
          _Glyph(start, c.length, box.left, dy, lit.painter, rest.painter),
        );
      }
      start += c.length;
      i++;
    }
    _glyphRows = rows;
  }

  /// 晕彩的两端：强调色，以及色相偏转后稍亮的一端。
  (Color, Color) _auroraColors() {
    final hsl = HSLColor.fromColor(_accent);
    final to = hsl
        .withHue((hsl.hue + 52) % 360)
        .withLightness(math.min(.86, hsl.lightness + .06))
        .toColor();
    return (_accent, to);
  }

  void _disposeGlyphs() {
    for (final entry in _painters.values) {
      entry.release();
    }
    _painters.clear();
    _glyphRows = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _sung.addListener(markNeedsPaint);
    // 系统或网页的后备字体晚到时，逐字排版要重做，否则缺字会一直显示成方框。
    PaintingBinding.instance.systemFonts.addListener(_invalidate);
  }

  @override
  void detach() {
    _sung.removeListener(markNeedsPaint);
    PaintingBinding.instance.systemFonts.removeListener(_invalidate);
    super.detach();
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final painter = _measureParagraph(constraints.maxWidth);
    final measured = constraints.constrain(painter.size);
    painter.dispose();
    return measured;
  }

  TextPainter _measureParagraph(double width) {
    final painter = TextPainter();
    _configurePainter(painter, _effectiveStyle);
    painter.layout(
      minWidth: _textAlign == TextAlign.center && width.isFinite ? width : 0,
      maxWidth: width,
    );
    return painter;
  }

  @override
  void performLayout() {
    _prepare(constraints.maxWidth);
    size = constraints.constrain(Size(_lit.width, _lit.height));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicWidth(double height) {
    final painter = _measureParagraph(double.infinity);
    final width = painter.maxIntrinsicWidth;
    painter.dispose();
    return width;
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final painter = _measureParagraph(double.infinity);
    final width = painter.minIntrinsicWidth;
    painter.dispose();
    return width;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final rows = _glyphRows;
    if (rows == null) {
      _paintWholeLine(context.canvas, offset);
    } else {
      for (final row in rows) {
        if (row.isNotEmpty) _paintGlyphs(context.canvas, offset, row);
      }
    }
  }

  /// 每个字的进度：0 未唱，1 唱完。
  double _progress(_Glyph g, double chars) =>
      ((chars - g.start) / g.length).clamp(0.0, 1.0);

  static double _easeOut(double t) {
    final u = 1 - t;
    return 1 - u * u * u;
  }

  /// 末尾略冲过头再回来，用于「浮现」落到基线。
  static double _easeOutBack(double t) {
    const c = 1.7;
    final u = t - 1;
    return 1 + (c + 1) * u * u * u + c * u * u;
  }

  /// 在 [under] 上按 [alpha] 叠画 [over]。
  void _blend(
    Canvas canvas,
    TextPainter under,
    TextPainter over,
    Offset origin,
    Rect box,
    double alpha,
    double fs,
  ) {
    if (alpha < .5 / 255) return under.paint(canvas, origin);
    if (alpha >= 1) return over.paint(canvas, origin);
    under.paint(canvas, origin);
    canvas.saveLayer(
      box.inflate(fs * .6),
      Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
    );
    over.paint(canvas, origin);
    canvas.restore();
  }

  /// 引线：从行首到唱到的位置一道强调色细线，正在唱时线头带一点柔光。
  void _paintTracer(
    Canvas canvas,
    Offset offset,
    List<_Glyph> glyphs,
    double sweepX,
    double chars,
    double fs,
  ) {
    final first = glyphs.first;
    if (chars <= first.start) return;
    final y = offset.dy + first.dy + first.size.height + fs * .06;
    final left = offset.dx + first.left;
    final last = glyphs.last;
    final end = math.max(first.left, last.left + last.size.width);
    final right = offset.dx + sweepX.clamp(first.left, end);
    final width = math.max(1.5, fs * .075);
    canvas.drawLine(
      Offset(left, y),
      Offset(right, y),
      Paint()
        ..color = _accent
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
    if (chars < last.start + last.length) {
      canvas.drawCircle(
        Offset(right, y),
        width * 2,
        Paint()
          ..color = _accent.withValues(alpha: .5)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 1.6),
      );
    }
  }

  void _paintGlyphs(Canvas canvas, Offset offset, List<_Glyph> glyphs) {
    final chars = _sung.value;
    final fs = _fontSize;
    final ink = _effect == WordEffect.ink;
    final rise = _effect == WordEffect.rise;

    // 字素按原文下标排列，未唱部分是连续的后缀（包括从右往左的文字）。
    var waiting = 0;
    while (waiting < glyphs.length && glyphs[waiting].start < chars) {
      waiting++;
    }
    var sweepX = double.negativeInfinity;
    final last = glyphs.last;
    if (chars >= last.start + last.length) {
      sweepX = double.infinity;
    } else if (waiting > 0) {
      final g = glyphs[waiting - 1];
      sweepX = g.left + _progress(g, chars) * g.size.width;
    }
    final feather = fs * .65;

    if (_effect == WordEffect.tracer) {
      _paintTracer(canvas, offset, glyphs, sweepX, chars, fs);
    }

    // 同一视觉行的未唱部分只合成一次，不为每个字分配列表、图层或滤镜。
    if ((ink || rise) && waiting < glyphs.length) {
      final first = glyphs.first;
      final layer = Paint();
      if (ink) {
        final blur = fs * .09;
        layer.imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur);
      } else {
        layer.color = const Color(0x73000000);
      }
      final drop = fs * (ink ? .08 : .26);
      canvas.saveLayer(
        (offset.translate(0, first.dy + drop) &
                Size(size.width, first.size.height))
            .inflate(fs),
        layer,
      );
      for (var i = waiting; i < glyphs.length; i++) {
        final g = glyphs[i];
        g.rest.paint(canvas, offset.translate(g.left, g.dy + drop));
      }
      canvas.restore();
    }

    // 聚光扫过以后，无光晕的字都停在同一亮度。整段共用一个透明层。
    var settled = 0;
    if (_effect == WordEffect.spotlight) {
      while (settled < waiting) {
        final g = glyphs[settled];
        if (chars < _text.length &&
            (chars < g.start + g.length ||
                chars - g.start - g.length / 2 < 1.65)) {
          break;
        }
        g.rest.paint(canvas, offset.translate(g.left, g.dy));
        settled++;
      }
      if (settled > 0) {
        final first = glyphs.first;
        canvas.saveLayer(
          (offset.translate(0, first.dy) & Size(size.width, first.size.height))
              .inflate(fs),
          Paint()..color = const Color.fromRGBO(0, 0, 0, .62),
        );
        for (var i = 0; i < settled; i++) {
          final g = glyphs[i];
          g.lit.paint(canvas, offset.translate(g.left, g.dy));
        }
        canvas.restore();
      }
    }
    final count = ink || rise ? waiting : glyphs.length;
    for (var i = settled; i < count; i++) {
      final g = glyphs[i];
      final p = _progress(g, chars);
      final e = _easeOut(p);
      final hold = p > 0 && p < 1 && _holds.contains(g.start);
      final wave = hold ? math.sin(math.pi * p) : 0.0;
      final lift = switch (_effect) {
        WordEffect.ink => fs * .08 * (1 - e),
        WordEffect.rise => fs * .26 * (1 - _easeOutBack(e)),
        WordEffect.spotlight => 0.0,
        _ => -fs * .12 * e,
      };
      // 只有尾音需要缩放，其余字直接按最终坐标画。
      final origin = offset.translate(g.left, g.dy + lift);
      final box = origin & g.size;
      if (wave > 0) {
        final center = box.center;
        canvas
          ..save()
          ..translate(center.dx, center.dy)
          ..scale(1 + .07 * wave)
          ..translate(-center.dx, -center.dy);
        _paintGlow(canvas, g, origin, box, fs, wave);
      }

      if (rise) {
        _blend(canvas, g.rest, g.lit, origin, box, e, fs);
      } else if (_effect == WordEffect.spotlight) {
        // 离正在唱的位置越近越亮；整行唱完后都回到「唱过」的亮度。
        final d = chars - (g.start + g.length / 2);
        final focus = d.abs() >= 2.4 ? 0.0 : math.exp(-(d * d) / .9);
        final level = math.max(.62 * e, focus);
        if (focus > .05) _paintGlow(canvas, g, origin, box, fs, focus * .8);
        _blend(canvas, g.rest, g.lit, origin, box, level, fs);
      } else if (ink) {
        if (p >= 1) {
          g.lit.paint(canvas, origin);
        } else {
          final blur = math.max(.001, fs * .09 * (1 - e));
          canvas.saveLayer(
            box.inflate(fs * .6),
            Paint()
              ..imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          );
          g.rest.paint(canvas, origin);
          canvas.saveLayer(
            box.inflate(fs * .6),
            Paint()..color = Color.fromRGBO(0, 0, 0, e),
          );
          g.lit.paint(canvas, origin);
          canvas
            ..restore()
            ..restore();
        }
      } else {
        final local = sweepX - g.left;
        if (local - feather >= g.size.width) {
          g.lit.paint(canvas, origin);
        } else if (local + feather <= 0) {
          g.rest.paint(canvas, origin);
        } else {
          // 交界落在这个字上：先画未唱色，再画点亮色并用横向渐变抹掉右侧。
          g.rest.paint(canvas, origin);
          final layer = box.inflate(fs * .6);
          canvas.saveLayer(layer, Paint());
          g.lit.paint(canvas, origin);
          final x = origin.dx + local - feather;
          canvas.drawRect(
            layer,
            Paint()
              ..blendMode = BlendMode.dstIn
              ..shader = const LinearGradient(
                colors: [Color(0xFF000000), Color(0x00000000)],
              ).createShader(Rect.fromLTWH(x, box.top, feather * 2, 1)),
          );
          canvas.restore();
        }
      }
      if (wave > 0) canvas.restore();
    }
  }

  /// 尾音的光晕：点亮色的字形模糊后染成强调色，垫在字下面。
  void _paintGlow(
    Canvas canvas,
    _Glyph g,
    Offset origin,
    Rect box,
    double fs,
    double wave,
  ) {
    final glow = _effect == WordEffect.ink ? _color : _accent;
    final sigma = fs * .28 * wave;
    canvas.saveLayer(
      box.inflate(fs),
      Paint()
        ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma)
        ..colorFilter = ColorFilter.mode(
          glow.withValues(alpha: .75 * wave),
          BlendMode.srcIn,
        ),
    );
    g.lit.paint(canvas, origin);
    canvas.restore();
  }

  /// 被省略的长行：整行柔边扫光，不做逐字动作。
  void _paintWholeLine(Canvas canvas, Offset offset) {
    _rest!.paint(canvas, offset);
    final chars = _sung.value;
    if (chars <= 0) return;
    if (chars >= _text.length) {
      _lit.paint(canvas, offset);
      return;
    }
    final x = _sungX(chars);
    final feather = _fontSize * .65;
    final bounds = offset & size;
    canvas.saveLayer(bounds, Paint());
    _lit.paint(canvas, offset);
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader =
            const LinearGradient(
              colors: [Color(0xFF000000), Color(0x00000000)],
            ).createShader(
              Rect.fromLTWH(
                offset.dx + x - feather,
                bounds.top,
                feather * 2,
                1,
              ),
            ),
    );
    canvas.restore();
  }

  /// 第 [chars] 个字符处的横坐标，小数部分在相邻两个光标之间插值。
  double _sungX(double chars) {
    final i = chars.floor();
    final x0 = _caret(i);
    final f = chars - i;
    if (f == 0) return x0;
    return x0 + (_caret(i + 1) - x0) * f;
  }

  double _caret(int i) =>
      _lit.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dx;

  @override
  void dispose() {
    _disposeGlyphs();
    _lit.dispose();
    _rest?.dispose();
    super.dispose();
  }
}
