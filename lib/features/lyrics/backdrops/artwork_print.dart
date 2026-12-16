import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/motion.dart';
import '../styles/legacy_lyrics_look.dart';
import 'artwork_color_grid.dart';

/// The five full-bleed prints share a cover decode and a local paint clock.
/// Layout and glyph shaping run on cover/size changes, outside the paint loop.
class ArtworkPrint extends StatefulWidget {
  const ArtworkPrint({
    super.key,
    required this.look,
    required this.cover,
    required this.background,
    required this.playing,
    required this.animate,
  });

  final LegacyLyricsLook look;
  final CoverArt cover;
  final Color background;
  final bool playing, animate;

  @override
  State<ArtworkPrint> createState() => _ArtworkPrintState();
}

class _ArtworkPrintState extends State<ArtworkPrint>
    with SingleTickerProviderStateMixin {
  final _time = ValueNotifier(4.0);
  late final Ticker _ticker = createTicker(_tick);
  late ArtworkColorGrid _grid = ArtworkColorGrid.fallback(widget.cover.hue);
  _PrintPainter? _painter;
  var _lastFrame = Duration.zero;
  var _request = 0;

  @override
  void initState() {
    super.initState();
    _loadCover();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(ArtworkPrint old) {
    super.didUpdateWidget(old);
    if (old.cover != widget.cover) {
      _loadCover();
    }
    if (old.look != widget.look || old.background != widget.background) {
      _resetPainter();
    }
    _syncTicker();
  }

  Future<void> _loadCover() async {
    final request = ++_request;
    final cover = widget.cover;
    final grid = await ArtworkColorGrid.load(cover);
    if (!mounted || request != _request) return;
    setState(() {
      _grid = grid ?? ArtworkColorGrid.fallback(cover.hue);
      _resetPainter();
    });
  }

  void _resetPainter() {
    _painter?.release();
    _painter = null;
  }

  void _syncTicker() {
    final visible = TickerMode.valuesOf(context).enabled;
    if (widget.animate && visible && !Motion.reduced(context)) {
      if (!_ticker.isActive) {
        _lastFrame = Duration.zero;
        _ticker.start();
      }
    } else {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final delta = elapsed - _lastFrame;
    if (delta < const Duration(milliseconds: 32)) return;
    _lastFrame = elapsed;
    // A tab that was suspended should continue from the frame it last painted.
    _time.value +=
        delta.inMicroseconds.clamp(0, 100000) /
        Duration.microsecondsPerSecond *
        (widget.playing ? 1 : .2);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    _resetPainter();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _painter ??= _PrintPainter(
        widget.look,
        widget.background,
        _grid,
        _time,
      ),
      isComplex: true,
      willChange: widget.animate && !Motion.reduced(context),
      child: const SizedBox.expand(),
    ),
  );
}

class _PrintPainter extends CustomPainter {
  _PrintPainter(this.look, this.background, this.grid, this.time)
    : super(repaint: time);

  final LegacyLyricsLook look;
  final Color background;
  final ArtworkColorGrid grid;
  final ValueNotifier<double> time;
  final _paint = Paint();
  Size? _size;
  _CellField? _cells;
  _ContourField? _contours;
  ui.Picture? _glyphs;
  late Color _light;
  late Color _deep;

  void release() {
    _glyphs?.dispose();
    _glyphs = null;
  }

  void _layout(Size size) {
    if (size == _size) return;
    _size = size;
    release();
    _light = Color.lerp(grid.edge(top: true), Colors.white, .48)!;
    _deep = Color.lerp(background, grid.edge(top: false), .24)!;
    if (look == LegacyLyricsLook.contours) {
      _contours = _ContourField(grid, _light);
      return;
    }
    final (columns, maxRows, rowStretch) = switch (look) {
      LegacyLyricsLook.halftone => (26, 80, 1.0),
      LegacyLyricsLook.pixelMosaic => (18, 60, 1.0),
      LegacyLyricsLook.dither => (60, 160, 1.0),
      _ => (40, 100, 10 / 9),
    };
    _cells = _CellField(grid, size, columns, maxRows, rowStretch);
    if (look == LegacyLyricsLook.glyphField) _glyphs = _drawGlyphs(_cells!);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    _layout(size);
    final seconds = time.value;
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    _paint
      ..style = PaintingStyle.fill
      ..color = _deep;
    canvas.drawRect(rect, _paint);
    switch (look) {
      case LegacyLyricsLook.halftone:
        _halftone(canvas, size, seconds);
      case LegacyLyricsLook.pixelMosaic:
        _mosaic(canvas, size, seconds);
      case LegacyLyricsLook.contours:
        _contours!.paint(canvas, size, seconds, _paint);
      case LegacyLyricsLook.dither:
        _dither(canvas, seconds);
      case LegacyLyricsLook.glyphField:
        canvas.drawPicture(_glyphs!);
        _scan(canvas, size, seconds);
      default:
        break;
    }
    canvas.restore();
  }

  void _halftone(Canvas canvas, Size size, double seconds) {
    final cells = _cells!;
    for (var y = 0; y < cells.rows; y++) {
      final position = (y + .5) * cells.height;
      final centerFade = (position / size.height - .5) / .2;
      final alpha = 1 - .2 * math.exp(-centerFade * centerFade);
      for (var x = 0; x < cells.columns; x++) {
        final i = y * cells.columns + x;
        final swell = 1 + .1 * math.sin(seconds * .8 + (x + y) * .35);
        _paint.color = cells.colors[i].withValues(alpha: alpha);
        canvas.drawCircle(
          Offset((x + .5) * cells.width, position),
          cells.width * .5 * (.12 + .88 * cells.luma[i]) * swell,
          _paint,
        );
      }
    }
  }

  void _mosaic(Canvas canvas, Size size, double seconds) {
    final cells = _cells!;
    final sweep = seconds * 60 % (size.height + 160) - 80;
    final inset = cells.width * .05;
    for (var y = 0; y < cells.rows; y++) {
      final top = y * cells.height;
      final glow =
          math.max(0.0, 1 - (top + cells.height / 2 - sweep).abs() / 80) * .35;
      for (var x = 0; x < cells.columns; x++) {
        final color = cells.colors[y * cells.columns + x];
        final flicker =
            1 + .08 * math.sin(seconds * 1.4 + ((x * 7 + y * 13) % 17));
        double channel(double value) =>
            (value * flicker + (1 - value * flicker) * glow).clamp(0, 1);
        _paint.color = Color.from(
          alpha: 1,
          red: channel(color.r),
          green: channel(color.g),
          blue: channel(color.b),
        );
        canvas.drawRect(
          Rect.fromLTRB(
            x * cells.width + inset,
            top + inset,
            (x + 1) * cells.width - inset,
            top + cells.height - inset,
          ),
          _paint,
        );
      }
    }
  }

  void _dither(Canvas canvas, double seconds) {
    const bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
    final cells = _cells!;
    final points = cells.points;
    final shift = .08 * math.sin(seconds * .5);
    var count = 0;
    for (var y = 0; y < cells.rows; y++) {
      for (var x = 0; x < cells.columns; x++) {
        final threshold = (bayer[(y & 3) * 4 + (x & 3)] + .5) / 16;
        if ((cells.normalized(y * cells.columns + x) + shift) * 1.15 <=
            threshold) {
          continue;
        }
        points[count++] = (x + .5) * cells.width;
        points[count++] = (y + .5) * cells.height;
      }
    }
    _paint
      ..color = _light
      ..strokeWidth = cells.width
      ..strokeCap = StrokeCap.square;
    canvas.drawRawPoints(
      ui.PointMode.points,
      Float32List.sublistView(points, 0, count),
      _paint,
    );
  }

  ui.Picture _drawGlyphs(_CellField cells) {
    const ramp = ' .,:;i1tfLCG08@';
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final glyphs = <(String, Color), TextPainter>{};
    for (var y = 0; y < cells.rows; y++) {
      for (var x = 0; x < cells.columns; x++) {
        final i = y * cells.columns + x;
        final level = math.pow(cells.normalized(i), .72);
        final char =
            ramp[(level * ramp.length).floor().clamp(0, ramp.length - 1)];
        if (char == ' ') continue;
        final color = Color.lerp(cells.colors[i], Colors.white, .23)!;
        final glyph = glyphs.putIfAbsent(
          (char, color),
          () => TextPainter(
            textDirection: TextDirection.ltr,
            text: TextSpan(
              text: char,
              style: TextStyle(
                color: color,
                fontSize: cells.height * .98,
                fontFamily: 'EchoMono',
              ),
            ),
          )..layout(),
        );
        glyph.paint(
          canvas,
          Offset(
            (x + .5) * cells.width - glyph.width / 2,
            (y + .5) * cells.height - glyph.height / 2,
          ),
        );
      }
    }
    final picture = recorder.endRecording();
    for (final glyph in glyphs.values) {
      glyph.dispose();
    }
    return picture;
  }

  void _scan(Canvas canvas, Size size, double seconds) {
    final reach = size.height * .07;
    final y =
        seconds * 70 * size.height / 740 % (size.height + 2 * reach) - reach;
    final band = Rect.fromLTWH(0, y - reach, size.width, 2 * reach);
    _paint.shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Colors.transparent, Color(0x33FFFFFF), Colors.transparent],
    ).createShader(band);
    canvas.drawRect(band, _paint);
    _paint.shader = null;
  }

  @override
  bool shouldRepaint(_PrintPainter old) => true;
}

class _CellField {
  _CellField(
    ArtworkColorGrid grid,
    Size size,
    this.columns,
    int maxRows,
    double stretch,
  ) : width = size.width / columns,
      height = math.max(size.width / columns * stretch, size.height / maxRows) {
    rows = (size.height / height).ceil();
    colors = [
      for (var y = 0; y < rows; y++)
        for (var x = 0; x < columns; x++)
          grid.sample((x + .5) / columns, (y + .5) * height / size.height),
    ];
    luma = colors.map(_luma).toList(growable: false);
    _low = luma.reduce(math.min);
    _span = math.max(.02, luma.reduce(math.max) - _low);
  }

  final int columns;
  final double width, height;
  late final int rows;
  late final List<Color> colors;
  late final List<double> luma;
  late final double _low, _span;
  late final points = Float32List(rows * columns * 2);

  double normalized(int i) => (luma[i] - _low) / _span;
}

double _luma(Color c) => c.r * .2126 + c.g * .7152 + c.b * .0722;

class _ContourField {
  _ContourField(ArtworkColorGrid grid, Color tint) : side = grid.side {
    final field = grid.colors.map(_luma).toList(growable: false);
    final low = field.reduce(math.min);
    final span = math.max(.02, field.reduce(math.max) - low);
    values = [for (final luminance in field) (luminance - low) / span];
    colors = [
      for (var i = 0; i < _levels; i++) Color.lerp(tint, Colors.white, i / 36)!,
    ];
  }

  static const _levels = 18;
  final int side;
  late final List<double> values;
  late final List<Color> colors;
  final _path = Path();

  void paint(Canvas canvas, Size size, double seconds, Paint paint) {
    final stepX = size.width / (side - 1);
    final stepY = size.height / (side - 1);
    final drift = seconds * .05 % 1;
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width / 240
      ..strokeCap = StrokeCap.round;
    for (var level = 0; level < _levels; level++) {
      final cut = (level + drift) / _levels;
      _path.reset();
      for (var y = 0; y < side - 1; y++) {
        for (var x = 0; x < side - 1; x++) {
          final i = y * side + x;
          final a = values[i], b = values[i + 1];
          final c = values[i + side + 1], d = values[i + side];
          final mask =
              (a >= cut ? 1 : 0) |
              (b >= cut ? 2 : 0) |
              (c >= cut ? 4 : 0) |
              (d >= cut ? 8 : 0);
          if (mask == 0 || mask == 15) continue;
          final left = x * stepX, top = y * stepY;
          final right = left + stepX, bottom = top + stepY;
          final topX = left + stepX * (cut - a) / (b - a);
          final rightY = top + stepY * (cut - b) / (c - b);
          final bottomX = left + stepX * (cut - d) / (c - d);
          final leftY = top + stepY * (cut - a) / (d - a);
          switch (mask) {
            case 1 || 14:
              _segment(left, leftY, topX, top);
            case 2 || 13:
              _segment(topX, top, right, rightY);
            case 3 || 12:
              _segment(left, leftY, right, rightY);
            case 4 || 11:
              _segment(right, rightY, bottomX, bottom);
            case 5:
              _segment(left, leftY, topX, top);
              _segment(right, rightY, bottomX, bottom);
            case 6 || 9:
              _segment(topX, top, bottomX, bottom);
            case 7 || 8:
              _segment(left, leftY, bottomX, bottom);
            case 10:
              _segment(topX, top, right, rightY);
              _segment(left, leftY, bottomX, bottom);
          }
        }
      }
      paint.color = colors[level];
      canvas.drawPath(_path, paint);
    }
  }

  void _segment(double x, double y, double endX, double endY) {
    _path
      ..moveTo(x, y)
      ..lineTo(endX, endY);
  }
}
