import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import 'phosphor_tone.dart';

/// 荧光屏：显像管的底光，盖在内容上的扫描线、暗角和颗粒。
///
/// - 打开时像老显示器通电：先亮起一道横线，再上下展开成整屏。
/// - [channel] 变化（换歌）时整屏横向撕裂、抖动一下，像换台。
/// - 播放时颗粒跳动、亮度轻微闪烁；暂停时全部停住。
///
/// 底光、扫描线和暗角只画一次；逐帧重绘的只有最上面一层薄薄的动态效果。
class PhosphorScreen extends StatefulWidget {
  const PhosphorScreen({
    super.key,
    required this.frame,
    required this.channel,
    required this.child,
  });

  /// 动效时钟（秒），播放时逐帧前进。
  final ValueListenable<double> frame;

  /// 当前频道，通常是曲目 ID。
  final Object channel;
  final Widget child;

  @override
  State<PhosphorScreen> createState() => _PhosphorScreenState();
}

class _PhosphorScreenState extends State<PhosphorScreen>
    with TickerProviderStateMixin {
  late final AnimationController _power = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  );
  late final AnimationController _glitch = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );
  late final Listenable _fx = Listenable.merge([_power, _glitch]);
  ui.Image? _noise;

  @override
  void initState() {
    super.initState();
    _grain().then((image) {
      if (mounted) {
        setState(() => _noise = image);
      } else {
        image.dispose();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_power.isDismissed) {
      Motion.reduced(context) ? _power.value = 1 : _power.forward();
    }
  }

  @override
  void didUpdateWidget(PhosphorScreen old) {
    super.didUpdateWidget(old);
    if (old.channel != widget.channel && !Motion.reduced(context)) {
      _glitch.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _power.dispose();
    _glitch.dispose();
    _noise?.dispose();
    super.dispose();
  }

  /// 一小块随机灰度颗粒，平铺并逐帧错位，就是屏幕上的噪点。
  static Future<ui.Image> _grain() {
    const side = 128;
    final rng = math.Random(26);
    final pixels = Uint8List(side * side * 4);
    for (var i = 0; i < side * side; i++) {
      final v = rng.nextDouble();
      // 像素按预乘透明度存放。
      final a = (v * v * v * v * v * 13).round();
      pixels
        ..[i * 4] = a * 190 ~/ 255
        ..[i * 4 + 1] = a
        ..[i * 4 + 2] = a * 205 ~/ 255
        ..[i * 4 + 3] = a;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      side,
      side,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const RepaintBoundary(
        child: CustomPaint(painter: _Tube(), child: SizedBox.expand()),
      ),
      AnimatedBuilder(
        animation: _fx,
        child: widget.child,
        builder: (context, child) {
          final power = _power.value;
          final glitch = _glitch.isAnimating ? _glitch.value : 1.0;
          if (power >= 1 && glitch >= 1) return child!;
          // 通电：前 30% 是一道横线向两边拉开，之后上下展开并略微过冲。
          final sx = power < .3
              ? .15 + .85 * Curves.easeOutCubic.transform(power / .3)
              : 1.0;
          final sy = power < .3
              ? .006
              : .006 + .994 * Curves.easeOutBack.transform((power - .3) / .7);
          // 换台：前段横向抖动最强，随后衰减。
          final shake = glitch < 1
              ? math.sin(glitch * 71) * 9 * math.pow(1 - glitch, 2)
              : 0.0;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(shake, 0, 0, 1)
              ..scaleByDouble(sx, sy, 1, 1),
            child: child,
          );
        },
      ),
      const IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(painter: _Glass(), child: SizedBox.expand()),
        ),
      ),
      IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _Live(
              frame: widget.frame,
              power: _power,
              glitch: _glitch,
              noise: _noise,
              pixelRatio: MediaQuery.devicePixelRatioOf(context),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ],
  );
}

class _Tube extends CustomPainter {
  const _Tube();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = PhosphorTone.bg);
    // 屏幕中心略亮，像荧光粉被激发的底光。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -.1),
          radius: .95,
          colors: [Color(0x146CFF8F), Color(0x00000000)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_Tube old) => false;
}

/// 盖在文字上的玻璃：扫描线、暗角和四周的弧面反光。
class _Glass extends CustomPainter {
  const _Glass();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final lines = Path();
    for (var y = 1.0; y < size.height; y += 3) {
      lines.addRect(Rect.fromLTWH(0, y, size.width, 1));
    }
    canvas.drawPath(lines, Paint()..color = const Color(0x33000000));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          radius: 1.0,
          colors: [Color(0x00000000), Color(0x00000000), Color(0xA6000000)],
          stops: [0, .58, 1],
        ).createShader(rect),
    );
    // 弧面玻璃左上角的一抹反光。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.85, -.9),
          radius: .7,
          colors: [Color(0x0DD2FFDA), Color(0x00D2FFDA)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_Glass old) => false;
}

/// 逐帧变化的部分：颗粒、闪烁、通电亮线和换台撕裂。
class _Live extends CustomPainter {
  _Live({
    required this.frame,
    required this.power,
    required this.glitch,
    required this.noise,
    required this.pixelRatio,
  }) : super(repaint: Listenable.merge([frame, power, glitch]));

  final ValueListenable<double> frame;
  final Animation<double> power, glitch;
  final ui.Image? noise;

  /// 颗粒按物理像素平铺，细到像荧光粉颗粒，而不是一块块马赛克。
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final t = frame.value;

    if (noise case final image?) {
      // 每秒换十二次随机错位，颗粒轻轻跳动；暂停时停在原处。
      final step = (t * 12).floor();
      final dx = (step * 37 % 128).toDouble(),
          dy = (step * 91 % 128).toDouble();
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ImageShader(
            image,
            TileMode.repeated,
            TileMode.repeated,
            (Matrix4.diagonal3Values(
              1 / pixelRatio,
              1 / pixelRatio,
              1,
            )..translateByDouble(dx, dy, 0, 1)).storage,
          ),
      );
    }

    // 很轻、很慢的亮度起伏，像电压略有波动；两个不成倍数的正弦相乘，不会形成节拍。
    final flicker = .5 + .5 * math.sin(t * 7.3) * math.sin(t * 2.9 + 1.1);
    canvas.drawRect(
      rect,
      Paint()..color = Color.fromRGBO(0, 0, 0, .006 * flicker),
    );

    _powerOn(canvas, size);
    _tear(canvas, size);
  }

  void _powerOn(Canvas canvas, Size size) {
    final p = power.value;
    if (p >= 1) return;
    final c = size.center(Offset.zero);
    // 横线：通电前段最亮，展开时淡去。
    final line = (1 - p / .55).clamp(0.0, 1.0);
    if (line > 0) {
      final w = size.width * (p < .3 ? .15 + .85 * (p / .3) : 1);
      final r = Rect.fromCenter(center: c, width: w, height: 3);
      canvas.drawRect(
        r.inflate(6),
        Paint()
          ..color = PhosphorTone.accent.withValues(alpha: .55 * line)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
      canvas.drawRect(
        r,
        Paint()..color = Colors.white.withValues(alpha: .9 * line),
      );
    }
    // 展开瞬间整屏过曝，然后回落。
    final flash = math.sin(math.pi * ((p - .25) / .5).clamp(0.0, 1.0));
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = PhosphorTone.accent.withValues(alpha: .09 * flash),
    );
  }

  void _tear(Canvas canvas, Size size) {
    if (!glitch.isAnimating) return;
    final g = glitch.value;
    final strength = math.pow(1 - g, 1.6).toDouble();
    final rng = math.Random((g * 18).floor());
    for (var i = 0; i < 6; i++) {
      final y = rng.nextDouble() * size.height;
      final h = 2 + rng.nextDouble() * 18;
      final x = (rng.nextDouble() - .5) * 60 * strength;
      canvas.drawRect(
        Rect.fromLTWH(x, y, size.width, h),
        Paint()
          ..color = (i.isEven ? PhosphorTone.accent : PhosphorTone.ink)
              .withValues(alpha: (.05 + rng.nextDouble() * .16) * strength),
      );
    }
    // 换台瞬间屏幕先暗一下。
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Color.fromRGBO(0, 0, 0, .35 * strength),
    );
  }

  @override
  bool shouldRepaint(_Live old) =>
      old.frame != frame ||
      old.power != power ||
      old.glitch != glitch ||
      old.noise != noise ||
      old.pixelRatio != pixelRatio;
}
