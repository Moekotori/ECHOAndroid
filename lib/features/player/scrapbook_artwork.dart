import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/motion.dart';
import '../library/track.dart';
import '../lyrics/styles/scrapbook_ink.dart';

/// 「手帐拼贴」封面：一张拍立得，顶上贴和纸胶带，右侧压一枚格式章。
class ScrapbookPhoto extends StatelessWidget {
  const ScrapbookPhoto({
    super.key,
    required this.photo,
    required this.side,
    this.album = '',
    this.year,
    this.quality,
  });

  final Widget photo;
  final double side;
  final String album;
  final int? year;
  final AudioQuality? quality;

  @override
  Widget build(BuildContext context) {
    final large = side >= 120;
    final width = side * .8;
    final pad = width * .05;
    final pic = width - pad * 2;
    final caption = large ? width * .2 : pad * 2.4;
    final height = pad + pic + caption;
    final stamp = width * .38;
    final format = quality;
    return Center(
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Transform.rotate(
                angle: -.038,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: ScrapbookInk.print,
                    boxShadow: [
                      BoxShadow(color: Color(0x143C2D1E), offset: Offset(0, 1)),
                      BoxShadow(
                        color: Color(0x383C2D1E),
                        blurRadius: 14,
                        spreadRadius: -4,
                        offset: Offset(0, 6),
                      ),
                      BoxShadow(
                        color: Color(0x593C2D1E),
                        blurRadius: 30,
                        spreadRadius: -18,
                        offset: Offset(0, 18),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
                    child: Column(
                      children: [
                        SizedBox.square(dimension: pic, child: photo),
                        SizedBox(
                          height: caption,
                          child: large && album.isNotEmpty
                              ? _Caption(album: album, year: year)
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (large)
              Positioned(
                top: -width * .035,
                left: (width - width * .5) / 2,
                child: Transform.rotate(
                  angle: .06,
                  child: CustomPaint(
                    size: Size(width * .5, width * .13),
                    painter: const ScrapbookTape(),
                  ),
                ),
              ),
            if (large && format != null && format.codec.isNotEmpty)
              Positioned(
                right: -stamp * .46,
                top: height * .6 - stamp / 2,
                child: Transform.rotate(
                  angle: -.24,
                  child: CustomPaint(
                    size: Size.square(stamp),
                    painter: _FormatStamp(quality: format),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({required this.album, required this.year});

  final String album;
  final int? year;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 6, end: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            album,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: ScrapbookInk.hand,
              fontFamilyFallback: ScrapbookInk.handFallback,
              fontSize: 19,
              color: ScrapbookInk.ink,
            ),
          ),
        ),
        if (year case final y? when y > 0)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6),
            child: Text(
              "'${(y % 100).toString().padLeft(2, '0')}",
              style: TextStyle(
                fontFamily: 'EchoMono',
                fontSize: 10,
                letterSpacing: 1,
                color: ScrapbookInk.soft(.38),
              ),
            ),
          ),
      ],
    ),
  );
}

/// 半透明和纸胶带：斜纹，两端撕口。
class ScrapbookTape extends CustomPainter {
  const ScrapbookTape({this.color = ScrapbookInk.tape});

  final Color color;

  static const _edge = [
    (0.0, .06),
    (.04, 0.0),
    (.07, .09),
    (.11, .02),
    (.89, 0.0),
    (.93, .08),
    (.96, .01),
    (1.0, .07),
    (.98, .30),
    (1.0, .52),
    (.97, .74),
    (1.0, .96),
    (.95, .91),
    (.91, 1.0),
    (.87, .93),
    (.13, 1.0),
    (.09, .92),
    (.05, .99),
    (.02, .91),
    (0.0, .70),
    (.03, .50),
    (0.0, .28),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addPolygon([
        for (final (x, y) in _edge) Offset(x * size.width, y * size.height),
      ], true);
    canvas
      ..save()
      ..clipPath(path)
      ..drawRect(
        Offset.zero & size,
        Paint()..color = color.withValues(alpha: .82),
      );
    final stripe = Paint()
      ..color = const Color(0x38FFFFFF)
      ..strokeWidth = size.height * .12;
    for (
      var x = -size.height;
      x < size.width + size.height;
      x += size.height * .34
    ) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        stripe,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ScrapbookTape old) => old.color != color;
}

/// 圆形橡皮章：外圈写音质档位，中间是编码和规格，墨迹带随机缺口。
class _FormatStamp extends CustomPainter {
  const _FormatStamp({required this.quality});

  final AudioQuality quality;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final center = size.center(Offset.zero);
    final ink = ScrapbookInk.spot.withValues(alpha: .88);
    canvas.saveLayer(Offset.zero & size, Paint());
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = ink;
    canvas
      ..drawCircle(center, s * .463, ring..strokeWidth = s * .03)
      ..drawCircle(center, s * .28, ring..strokeWidth = s * .015);

    final word = switch (quality.tier) {
      QualityTier.hiRes => 'HI-RES',
      QualityTier.dsd => 'DSD',
      QualityTier.lossy => 'ECHO',
      QualityTier.lossless => 'LOSSLESS',
    };
    // 外圈文字绕满一周：重复到放不下为止，余下的长度均摊成字距。
    final radius = s * .366;
    final style = TextStyle(
      fontFamily: 'EchoMono',
      fontSize: s * .088,
      fontWeight: FontWeight.w500,
      color: ink,
    );
    TextPainter glyph(String ch) => TextPainter(
      text: TextSpan(text: ch, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final unit = [for (final ch in 'ECHO · $word · '.characters) glyph(ch)];
    final unitWidth = unit.fold(0.0, (sum, g) => sum + g.width);
    final circle = math.pi * 2 * radius;
    final repeats = math.max(1, (circle / unitWidth).floor());
    final glyphs = [for (var i = 0; i < repeats; i++) ...unit];
    final spacing = (circle - unitWidth * repeats) / glyphs.length;
    var angle = -math.pi / 2;
    for (final g in glyphs) {
      final step = (g.width + spacing) / radius;
      canvas
        ..save()
        ..translate(center.dx, center.dy)
        ..rotate(angle + step / 2 + math.pi / 2)
        ..translate(-g.width / 2, -radius - g.height / 2);
      g.paint(canvas, Offset.zero);
      canvas.restore();
      angle += step;
    }

    void label(String text, double size, double dy) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: 'EchoMono',
            fontSize: size,
            fontWeight: FontWeight.w500,
            letterSpacing: size * .08,
            color: ink,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '',
      )..layout(maxWidth: s * .5);
      painter.paint(
        canvas,
        center + Offset(-painter.width / 2, dy - painter.height / 2),
      );
    }

    final codec = quality.mqa ? 'MQA' : quality.codec.toUpperCase();
    final spec = quality.spec == quality.codec ? '' : quality.spec;
    label(codec, s * .15, spec.isEmpty ? 0 : -s * .045);
    if (spec.isNotEmpty) label(spec, s * .08, s * .12);

    // 印泥没吃匀：固定种子的小块缺墨。
    final random = math.Random(11);
    final erase = Paint()..blendMode = BlendMode.dstOut;
    for (var i = 0; i < 90; i++) {
      erase.color = Color.fromRGBO(0, 0, 0, .35 + random.nextDouble() * .6);
      canvas.drawCircle(
        Offset(random.nextDouble() * s, random.nextDouble() * s),
        s * (.004 + random.nextDouble() * .012),
        erase,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FormatStamp old) =>
      old.quality.codec != quality.codec ||
      old.quality.spec != quality.spec ||
      old.quality.tier != quality.tier ||
      old.quality.mqa != quality.mqa;
}

/// 手写标题，下面用印章色笔划一道，换歌时重新画。
class ScrapbookTitle extends StatelessWidget {
  const ScrapbookTitle({super.key, required this.text, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => IntrinsicWidth(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: ScrapbookInk.hand,
            fontFamilyFallback: ScrapbookInk.handFallback,
            fontSize: size,
            height: 1.14,
            color: ScrapbookInk.ink,
          ),
        ),
        TweenAnimationBuilder<double>(
          key: ValueKey(text),
          tween: Tween(begin: 0, end: 1),
          duration: Motion.of(context, const Duration(milliseconds: 900)),
          curve: const Cubic(.4, .1, .2, 1),
          builder: (context, t, _) => CustomPaint(
            size: Size.fromHeight(size * .3),
            painter: _Underline(t),
          ),
        ),
      ],
    ),
  );
}

class _Underline extends CustomPainter {
  _Underline(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    final w = size.width / 200, h = size.height / 10;
    final path = Path()
      ..moveTo(2 * w, 6 * h)
      ..cubicTo(40 * w, 2 * h, 80 * w, 9 * h, 120 * w, 5 * h)
      ..cubicTo(160 * w, 1 * h, 180 * w, 3 * h, 198 * w, 6 * h);
    final drawn = t >= 1
        ? path
        : (Path()..addPath(
            path.computeMetrics().first.extractPath(
              0,
              path.computeMetrics().first.length * t,
            ),
            Offset.zero,
          ));
    canvas.drawPath(
      drawn,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..color = ScrapbookInk.spot,
    );
  }

  @override
  bool shouldRepaint(_Underline old) => old.t != t;
}

/// 歌词页顶部：手写标题和歌手，右边一张贴着胶带的小拍立得。
class ScrapbookLyricHeading extends StatelessWidget {
  const ScrapbookLyricHeading({
    super.key,
    required this.title,
    required this.artist,
    required this.cover,
  });

  final String title, artist;
  final CoverArt cover;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(26, 6, 26, 12),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScrapbookTitle(text: title, size: 26),
              const SizedBox(height: 2),
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: ScrapbookInk.soft(.62)),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Transform.rotate(
          angle: .07,
          child: SizedBox(
            width: 64,
            height: 72,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: ScrapbookInk.print,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x1A3C2D1E),
                          offset: Offset(0, 1),
                        ),
                        BoxShadow(
                          color: Color(0x4D3C2D1E),
                          blurRadius: 10,
                          spreadRadius: -4,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(5, 5, 5, 13),
                      child: CoverImage(cover, radius: 0, border: false),
                    ),
                  ),
                ),
                const Positioned(
                  top: -6,
                  left: 12,
                  child: CustomPaint(
                    size: Size(40, 14),
                    painter: ScrapbookTape(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
