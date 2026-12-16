import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/echo_wordmark.dart';
import '../../design/eq_bars.dart';
import '../../design/motion.dart';

/// 引导每页顶部的动画插图。
///
/// 每张图有两段动画：[active] 第一次变真时播一段「到场」（描线、发牌），
/// 之后循环一段轻微的常驻动画；离开这一页就停，不占时钟。
/// [shift] 是这一页离屏幕正中的距离（-1 到 1），插图里的元素随翻页再错开一点。
abstract class _HeroState<T extends StatefulWidget> extends State<T>
    with TickerProviderStateMixin {
  Duration get arriveLength;
  Duration get loopLength;
  bool get active;

  late final arrive = AnimationController(vsync: this, duration: arriveLength);
  late final loop = AnimationController(vsync: this, duration: loopLength);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    sync();
  }

  @override
  void didUpdateWidget(T old) {
    super.didUpdateWidget(old);
    sync();
  }

  void sync() {
    if (Motion.reduced(context)) {
      arrive.value = 1;
      loop.stop();
      return;
    }
    if (active && arrive.isDismissed) arrive.forward();
    if (active && !loop.isAnimating) loop.repeat();
    if (!active && loop.isAnimating) loop.stop();
  }

  @override
  void dispose() {
    arrive.dispose();
    loop.dispose();
    super.dispose();
  }
}

/// 第一页：ECHO 字标描出后，从 O 的圆心一圈圈荡开回声。
class EchoHero extends StatefulWidget {
  const EchoHero({
    super.key,
    required this.active,
    required this.trace,
    required this.reveal,
    required this.pulse,
  });

  final bool active;
  final Animation<double> trace, reveal, pulse;

  @override
  State<EchoHero> createState() => _EchoHeroState();
}

class _EchoHeroState extends _HeroState<EchoHero> {
  @override
  Duration get arriveLength => const Duration(milliseconds: 1);
  @override
  Duration get loopLength => const Duration(milliseconds: 3600);
  @override
  bool get active => widget.active;

  static const _height = 40.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        // 字母本身居中（到 O 的右缘），声波伸在右侧的留白里。
        final letters = EchoWordmark.ringCenterFor(_height).dx + _height / 2;
        final origin = Offset(
          (size.width - letters) / 2,
          (size.height - _height) / 2,
        );
        final ring = origin + EchoWordmark.ringCenterFor(_height);
        return Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _RingsPainter(
                    loop: loop,
                    strength: widget.reveal,
                    center: ring,
                    from: _height * .6,
                    reach: size.height * .5 - 2,
                    color: c.fg,
                  ),
                ),
              ),
            ),
            Positioned(
              left: origin.dx,
              top: origin.dy,
              child: EchoWordmark(
                color: c.fg,
                waveColor: c.accent,
                height: _height,
                trace: widget.trace,
                reveal: widget.reveal,
                pulse: widget.pulse,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 三道细圈从圆心依次荡开，越远越淡。
class _RingsPainter extends CustomPainter {
  _RingsPainter({
    required this.loop,
    required this.strength,
    required this.center,
    required this.from,
    required this.reach,
    required this.color,
  }) : super(repaint: Listenable.merge([loop, strength]));

  final Animation<double> loop, strength;
  final Offset center;
  final double from, reach;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = strength.value;
    if (s <= 0) return;
    for (var k = 0; k < 3; k++) {
      final p = (loop.value + k / 3) % 1;
      final eased = Curves.easeOutCubic.transform(p);
      final alpha = math.pow(1 - p, 2) * .22 * s;
      canvas.drawCircle(
        center,
        from + eased * (reach - from),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: alpha.toDouble()),
      );
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) =>
      old.center != center || old.reach != reach || old.color != color;
}

/// 添加音乐：三张封面从一叠里发成扇形，之后轻轻浮动；最前面一张在播放。
class LibraryHero extends StatefulWidget {
  const LibraryHero({super.key, required this.active, required this.shift});

  final bool active;
  final double shift;

  @override
  State<LibraryHero> createState() => _LibraryHeroState();
}

class _LibraryHeroState extends _HeroState<LibraryHero> {
  @override
  Duration get arriveLength => const Duration(milliseconds: 900);
  @override
  Duration get loopLength => const Duration(milliseconds: 4200);
  @override
  bool get active => widget.active;

  static const _seeds = [11, 4, 23];

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final side = math.min(box.maxHeight * .58, 116.0);
        return AnimatedBuilder(
          animation: Listenable.merge([arrive, loop]),
          builder: (context, _) {
            final deal = Motion.spring.transform(arrive.value);
            Widget card(int k) {
              final slot = k - 1; // -1 左、0 中、1 右
              final spread = deal + widget.shift.abs() * .25;
              final bob = math.sin((loop.value + k * .31) * 2 * math.pi) * 3.5;
              return Transform.translate(
                offset: Offset(
                  slot * side * .62 * spread + widget.shift * slot * 18,
                  slot.abs() * side * .1 * deal + bob,
                ),
                child: Transform.rotate(
                  angle: slot * .17 * spread,
                  child: Transform.scale(
                    scale: slot == 0 ? 1 : .9,
                    child: Container(
                      width: side,
                      height: side,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: c.isDark ? .35 : .08,
                            ),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CoverImage(
                              CoverArt(_seeds[k]),
                              radius: 0,
                              border: false,
                            ),
                            if (slot == 0)
                              Positioned(
                                right: 10,
                                bottom: 10,
                                child: EqBars(
                                  playing: widget.active,
                                  size: const Size(14, 16),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            // 两侧先画，中间一张压在最上面。
            return Stack(
              alignment: Alignment.center,
              children: [card(0), card(2), card(1)],
            );
          },
        );
      },
    );
  }
}

/// 连接电脑：手机和电脑的线稿先描出来，回声从手机传到电脑，
/// 两块屏幕上的跳动竖条一前一后同步。
class LinkHero extends StatefulWidget {
  const LinkHero({super.key, required this.active, required this.shift});

  final bool active;
  final double shift;

  @override
  State<LinkHero> createState() => _LinkHeroState();
}

class _LinkHeroState extends _HeroState<LinkHero> {
  @override
  Duration get arriveLength => const Duration(milliseconds: 1100);
  @override
  Duration get loopLength => const Duration(milliseconds: 2400);
  @override
  bool get active => widget.active;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _LinkPainter(
          arrive: arrive,
          loop: loop,
          shift: widget.shift,
          line: c.fg2,
          ink: c.fg,
        ),
      ),
    );
  }
}

class _LinkPainter extends CustomPainter {
  _LinkPainter({
    required this.arrive,
    required this.loop,
    required this.shift,
    required this.line,
    required this.ink,
  }) : super(repaint: Listenable.merge([arrive, loop]));

  final Animation<double> arrive, loop;
  final double shift;
  final Color line, ink;

  /// 画在 240×120 的格子里，按可用空间等比缩放。
  static const _box = Size(240, 120);

  static final _phone = RRect.fromLTRBR(
    18,
    14,
    64,
    106,
    const Radius.circular(10),
  );
  static final _screen = RRect.fromLTRBR(
    136,
    16,
    228,
    80,
    const Radius.circular(7),
  );

  @override
  void paint(Canvas canvas, Size size) {
    // 不铺满整宽：最多放大到 1.05 倍，留出呼吸的空白。
    final scale = math.min(
      math.min(size.width / _box.width, size.height / _box.height) * .9,
      1.05,
    );
    canvas
      ..save()
      ..translate(
        (size.width - _box.width * scale) / 2,
        (size.height - _box.height * scale) / 2,
      )
      ..scale(scale);

    final draw = Curves.easeInOutCubic.transform(arrive.value);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 / scale
      ..strokeCap = StrokeCap.round
      ..color = line;

    // 翻页时两台设备朝相反方向再错开一点。
    final drift = shift * 10;

    // 手机：机身、听筒，描线到场。
    canvas
      ..save()
      ..translate(-drift, 0);
    _traced(canvas, Path()..addRRect(_phone), draw, stroke);
    _traced(
      canvas,
      Path()
        ..moveTo(35, 21)
        ..lineTo(47, 21),
      draw,
      stroke,
    );
    _bars(canvas, const Offset(41, 66), draw, 0);
    canvas.restore();

    // 电脑：屏幕、支架、底座。
    canvas
      ..save()
      ..translate(drift, 0);
    _traced(canvas, Path()..addRRect(_screen), draw, stroke);
    _traced(
      canvas,
      Path()
        ..moveTo(182, 80)
        ..lineTo(182, 92)
        ..moveTo(164, 94)
        ..lineTo(200, 94),
      draw,
      stroke,
    );
    // 电脑的竖条比手机晚一拍，像是收到了回声。
    _bars(canvas, const Offset(182, 50), draw, .16);
    canvas.restore();

    // 回声弧：从手机右侧一道道往电脑走。
    final waves = ((arrive.value - .55) / .45).clamp(0.0, 1.0);
    if (waves > 0) {
      const center = Offset(70, 60);
      for (var k = 0; k < 4; k++) {
        final p = (loop.value + k / 4) % 1;
        final r = 8 + p * 56;
        final alpha = math.sin(p * math.pi) * .75 * waves;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: r),
          -.5,
          1,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round
            ..color = ink.withValues(alpha: ink.a * alpha),
        );
      }
    }
    canvas.restore();
  }

  /// 只画路径的前 [t]（0–1）一段，用来描线。
  void _traced(Canvas canvas, Path path, double t, Paint paint) {
    if (t <= 0) return;
    if (t >= 1) {
      canvas.drawPath(path, paint);
      return;
    }
    for (final PathMetric m in path.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * t), paint);
    }
  }

  /// 屏幕里的三根跳动竖条；[lag] 让电脑一侧慢半拍。
  void _bars(Canvas canvas, Offset center, double show, double lag) {
    final appear = ((show - .6) / .4).clamp(0.0, 1.0);
    if (appear <= 0) return;
    final paint = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = ink.withValues(alpha: ink.a * appear);
    for (var i = 0; i < 3; i++) {
      final phase = (loop.value - lag) * 2 * math.pi + i * 2.1;
      final h = (7 + 6 * (.5 + .5 * math.sin(phase * (1 + i * .35)))) * appear;
      final x = center.dx + (i - 1) * 8;
      canvas.drawLine(
        Offset(x, center.dy + 7),
        Offset(x, center.dy + 7 - h),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LinkPainter old) =>
      old.shift != shift || old.line != line || old.ink != ink;
}
