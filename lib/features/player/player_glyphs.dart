import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';

/// 播放页自绘图标，按 24 网格绘制。走带控制用圆角实心形，工具图标用 1.7 细线。
enum PlayerGlyphKind {
  play,
  pause,
  previous,
  next,
  repeat,
  repeatOne,
  shuffle,
  sequential,
  smartRadio,
  cast,
  casting,
  queue,
  close,
  more,
  heart,
  heartFilled,
  playlistAdd,
  lyrics,
  lyricsOn,
}

/// 播放页图标的统一尺寸：同一网格（24）、同一笔画，按层级只用三档大小。
abstract final class PlayerGlyphSize {
  /// 顶栏、播放方式、队列、投送、收藏。
  static const secondary = 24.0;

  /// 上一首、下一首。实心三角比线条图标显小，放大一档。
  static const skip = 34.0;

  /// 播放、暂停。
  static const primary = 54.0;

  /// 线条图标在 24 网格里左右各留 4 的空白；按钮贴边时向外移这么多，让笔画落在页边上。
  static double inset(double box, double glyph) =>
      (box - glyph) / 2 + glyph * 4 / 24;
}

class PlayerGlyph extends StatelessWidget {
  const PlayerGlyph(
    this.kind, {
    super.key,
    required this.color,
    this.size = 24,
  });

  final PlayerGlyphKind kind;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GlyphPainter(kind, color));
}

/// 播放/暂停键：两根竖条直接变形为三角，不叠化两张图。点击后立刻起动，
/// 先快后慢，短促收住。
class PlayPauseGlyph extends StatefulWidget {
  const PlayPauseGlyph({
    super.key,
    required this.playing,
    required this.color,
    this.size = 24,
  });

  /// true 显示暂停（正在播放）。
  final bool playing;
  final Color color;
  final double size;

  static const duration = Duration(milliseconds: 180);

  @override
  State<PlayPauseGlyph> createState() => _PlayPauseGlyphState();
}

class _PlayPauseGlyphState extends State<PlayPauseGlyph>
    with SingleTickerProviderStateMixin {
  late final _morph = AnimationController(
    vsync: this,
    duration: PlayPauseGlyph.duration,
    value: widget.playing ? 1 : 0,
  );
  late final _curve = CurvedAnimation(
    parent: _morph,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic.flipped,
  );

  @override
  void didUpdateWidget(PlayPauseGlyph old) {
    super.didUpdateWidget(old);
    if (old.playing == widget.playing) return;
    _morph.duration = Motion.of(context, PlayPauseGlyph.duration);
    widget.playing ? _morph.forward() : _morph.reverse();
  }

  @override
  void dispose() {
    _curve.dispose();
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(widget.size),
    painter: _PlayPausePainter(_curve, widget.color),
  );
}

class _PlayPausePainter extends CustomPainter {
  _PlayPausePainter(this.t, this.color) : super(repaint: t);

  /// 0 = 三角（播放），1 = 竖条（暂停）。
  final Animation<double> t;
  final Color color;

  // 三角按竖中线切成左右两块，各自对应一根竖条；四个点顺序一致（左上、右上、右下、左下）。
  static const _playLeft = [
    Offset(7.6, 5.2),
    Offset(13.2, 8.6),
    Offset(13.2, 15.4),
    Offset(7.6, 18.8),
  ];
  static const _playRight = [
    Offset(13.2, 8.6),
    Offset(18.8, 12),
    Offset(18.8, 12),
    Offset(13.2, 15.4),
  ];
  // 竖条内缩 1.7，再用 3.4 的圆角描边撑回 3.6 宽的圆头竖条，与静态图标同尺寸。
  static const _pauseLeft = [
    Offset(8.3, 6.7),
    Offset(8.5, 6.7),
    Offset(8.5, 17.3),
    Offset(8.3, 17.3),
  ];
  static const _pauseRight = [
    Offset(15.5, 6.7),
    Offset(15.7, 6.7),
    Offset(15.7, 17.3),
    Offset(15.5, 17.3),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final v = t.value;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 + (3.4 - 2.4) * v
      ..strokeJoin = StrokeJoin.round;
    for (final (a, b) in [(_playLeft, _pauseLeft), (_playRight, _pauseRight)]) {
      final path = Path()
        ..addPolygon([
          for (var i = 0; i < 4; i++) Offset.lerp(a[i], b[i], v)!,
        ], true);
      canvas
        ..drawPath(path, fill)
        ..drawPath(path, edge);
    }
  }

  @override
  bool shouldRepaint(_PlayPausePainter old) => old.t != t || old.color != color;
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.kind, this.color);
  final PlayerGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // 实心形再描一圈同色粗边，让三角的尖角变圆。
    final solid = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final soften = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round;

    void tri(List<Offset> p) {
      final path = Path()..addPolygon(p, true);
      canvas
        ..drawPath(path, solid)
        ..drawPath(path, soften);
    }

    void bar(double x, double y, double w, double h) => canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, w, h),
        Radius.circular(w / 2),
      ),
      solid,
    );

    void arrow(Offset tip, double dir) {
      // dir: 0 向右，π 向左，π/2 向下。
      const len = 2.6;
      for (final a in [dir + math.pi * .75, dir - math.pi * .75]) {
        canvas.drawLine(
          tip,
          tip + Offset(math.cos(a) * len, math.sin(a) * len),
          line,
        );
      }
    }

    switch (kind) {
      case PlayerGlyphKind.smartRadio:
        const center = Offset(12, 12);
        canvas.drawCircle(center, 1.5, solid);
        for (final radius in [4.5, 8.0]) {
          final ring = Rect.fromCircle(center: center, radius: radius);
          canvas.drawArc(ring, -math.pi / 3, 2 * math.pi / 3, false, line);
          canvas.drawArc(ring, 2 * math.pi / 3, 2 * math.pi / 3, false, line);
        }
      case PlayerGlyphKind.play:
        tri(const [Offset(7.6, 5.2), Offset(7.6, 18.8), Offset(18.8, 12)]);
      case PlayerGlyphKind.pause:
        bar(6.6, 5, 3.6, 14);
        bar(13.8, 5, 3.6, 14);
      case PlayerGlyphKind.previous:
        tri(const [Offset(18, 6.6), Offset(18, 17.4), Offset(9.4, 12)]);
        bar(5.6, 6.2, 2.4, 11.6);
      case PlayerGlyphKind.next:
        tri(const [Offset(6, 6.6), Offset(6, 17.4), Offset(14.6, 12)]);
        bar(16, 6.2, 2.4, 11.6);
      case PlayerGlyphKind.repeat || PlayerGlyphKind.repeatOne:
        final loop = Path()
          ..moveTo(4.5, 11)
          ..lineTo(4.5, 10)
          ..arcToPoint(const Offset(8, 6.5), radius: const Radius.circular(3.5))
          ..lineTo(19, 6.5)
          ..moveTo(19.5, 13)
          ..lineTo(19.5, 14)
          ..arcToPoint(
            const Offset(16, 17.5),
            radius: const Radius.circular(3.5),
          )
          ..lineTo(5, 17.5);
        canvas.drawPath(loop, line);
        arrow(const Offset(19, 6.5), 0);
        arrow(const Offset(5, 17.5), math.pi);
        if (kind == PlayerGlyphKind.repeatOne) {
          canvas
            ..drawLine(const Offset(12, 9.6), const Offset(12, 14.4), line)
            ..drawLine(const Offset(10.7, 10.7), const Offset(12, 9.6), line);
        }
      case PlayerGlyphKind.shuffle:
        final a = Path()
          ..moveTo(4, 7)
          ..lineTo(6.5, 7)
          ..cubicTo(11.5, 7, 12.5, 17, 17.5, 17)
          ..lineTo(19.5, 17);
        final b = Path()
          ..moveTo(4, 17)
          ..lineTo(6.5, 17)
          ..cubicTo(8, 17, 9, 16.1, 9.9, 14.9);
        final c = Path()
          ..moveTo(14.1, 9.1)
          ..cubicTo(15, 7.9, 16, 7, 17.5, 7)
          ..lineTo(19.5, 7);
        canvas
          ..drawPath(a, line)
          ..drawPath(b, line)
          ..drawPath(c, line);
        arrow(const Offset(19.5, 7), 0);
        arrow(const Offset(19.5, 17), 0);
      case PlayerGlyphKind.sequential:
        canvas
          ..drawLine(const Offset(4.5, 7), const Offset(19.5, 7), line)
          ..drawLine(const Offset(4.5, 12), const Offset(13, 12), line)
          ..drawLine(const Offset(4.5, 17), const Offset(11, 17), line)
          ..drawLine(const Offset(17, 11), const Offset(17, 18.5), line);
        arrow(const Offset(17, 18.5), math.pi / 2);
      case PlayerGlyphKind.cast || PlayerGlyphKind.casting:
        final screen = Path()
          ..moveTo(3.5, 9)
          ..lineTo(3.5, 7.5)
          ..arcToPoint(const Offset(5.5, 5.5), radius: const Radius.circular(2))
          ..lineTo(18.5, 5.5)
          ..arcToPoint(
            const Offset(20.5, 7.5),
            radius: const Radius.circular(2),
          )
          ..lineTo(20.5, 16.5)
          ..arcToPoint(
            const Offset(18.5, 18.5),
            radius: const Radius.circular(2),
          )
          ..lineTo(14, 18.5);
        canvas.drawPath(screen, line);
        for (final r in [4.0, 8.0]) {
          canvas.drawArc(
            Rect.fromCircle(center: const Offset(3.5, 18.5), radius: r),
            -math.pi / 2,
            math.pi / 2,
            false,
            line,
          );
        }
        canvas.drawCircle(const Offset(4, 18), 1.1, solid);
        if (kind == PlayerGlyphKind.casting) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTRB(9.5, 9, 17.5, 15),
              const Radius.circular(1),
            ),
            solid,
          );
        }
      case PlayerGlyphKind.close:
        canvas.drawPath(
          Path()
            ..moveTo(5, 9)
            ..lineTo(12, 16)
            ..lineTo(19, 9),
          line,
        );
      case PlayerGlyphKind.more:
        for (final x in [5.0, 12.0, 19.0]) {
          canvas.drawCircle(Offset(x, 12), 1.7, solid);
        }
      case PlayerGlyphKind.heart || PlayerGlyphKind.heartFilled:
        final heart = Path()
          ..moveTo(12, 19.6)
          ..cubicTo(6.2, 15.9, 3.6, 12.6, 3.6, 9.3)
          ..cubicTo(3.6, 6.7, 5.6, 4.8, 8, 4.8)
          ..cubicTo(9.7, 4.8, 11.1, 5.7, 12, 7.1)
          ..cubicTo(12.9, 5.7, 14.3, 4.8, 16, 4.8)
          ..cubicTo(18.4, 4.8, 20.4, 6.7, 20.4, 9.3)
          ..cubicTo(20.4, 12.6, 17.8, 15.9, 12, 19.6)
          ..close();
        if (kind == PlayerGlyphKind.heartFilled) canvas.drawPath(heart, solid);
        canvas.drawPath(heart, line);
      case PlayerGlyphKind.playlistAdd:
        // 与队列图标同一组横线，右下角的三角换成加号。
        canvas
          ..drawLine(const Offset(4.5, 6.5), const Offset(19.5, 6.5), line)
          ..drawLine(const Offset(4.5, 11.5), const Offset(13, 11.5), line)
          ..drawLine(const Offset(4.5, 16.5), const Offset(11, 16.5), line)
          ..drawLine(const Offset(14, 15.5), const Offset(20, 15.5), line)
          ..drawLine(const Offset(17, 12.5), const Offset(17, 18.5), line);
      case PlayerGlyphKind.lyrics || PlayerGlyphKind.lyricsOn:
        // 对话气泡里两行字；翻到歌词页时气泡填实、字镂空。
        final bubble = Path()
          ..addRRect(
            RRect.fromLTRBR(4, 5, 20, 16.6, const Radius.circular(3.6)),
          )
          ..moveTo(8.2, 16.6)
          ..lineTo(7.4, 20)
          ..lineTo(12, 16.6);
        const rows = [(8.2, 9.4, 15.8), (8.2, 12.6, 13.2)];
        if (kind == PlayerGlyphKind.lyricsOn) {
          canvas.saveLayer(const Rect.fromLTWH(0, 0, 24, 24), Paint());
          canvas
            ..drawPath(bubble, solid)
            ..drawPath(bubble, line);
          final cut = Paint()
            ..blendMode = BlendMode.clear
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.7
            ..strokeCap = StrokeCap.round;
          for (final (x, y, end) in rows) {
            canvas.drawLine(Offset(x, y), Offset(end, y), cut);
          }
          canvas.restore();
        } else {
          canvas.drawPath(bubble, line);
          for (final (x, y, end) in rows) {
            canvas.drawLine(Offset(x, y), Offset(end, y), line);
          }
        }
      case PlayerGlyphKind.queue:
        canvas
          ..drawLine(const Offset(4.5, 6.5), const Offset(19.5, 6.5), line)
          ..drawLine(const Offset(4.5, 11.5), const Offset(19.5, 11.5), line)
          ..drawLine(const Offset(4.5, 16.5), const Offset(11, 16.5), line);
        final p = Path()
          ..addPolygon(const [
            Offset(14.6, 14.4),
            Offset(14.6, 19.6),
            Offset(19, 17),
          ], true);
        canvas
          ..drawPath(p, solid)
          ..drawPath(
            p,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2
              ..strokeJoin = StrokeJoin.round,
          );
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.kind != kind || old.color != color;
}
