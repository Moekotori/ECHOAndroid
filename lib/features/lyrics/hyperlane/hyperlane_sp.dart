import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/motion.dart';
import '../../settings/settings_controller.dart';
import 'hyperlane_frame.dart';
import 'hyperlane_look.dart';

/// Hyperlane SP 的封面投影。复用取色用的缩略图，动态光轨只采样纹理。
class HyperlaneSp extends StatefulWidget {
  const HyperlaneSp({
    super.key,
    required this.cover,
    required this.ink,
    required this.frame,
  });

  final CoverArt cover;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;

  @override
  State<HyperlaneSp> createState() => _HyperlaneSpState();
}

class _HyperlaneSpState extends State<HyperlaneSp> {
  ui.Image? _image;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(HyperlaneSp old) {
    super.didUpdateWidget(old);
    if (old.cover != widget.cover) _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    ui.Codec? codec;
    ui.Image? image;
    try {
      final bytes = await CoverImage.thumbnailBytes(widget.cover);
      if (!mounted || request != _request) return;
      if (bytes != null && bytes.isNotEmpty) {
        codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: 160,
          targetHeight: 160,
          allowUpscaling: false,
        );
        image = (await codec.getNextFrame()).image;
      }
    } on Object {
      // 封面不可解码时保留由当前色板生成的光轨。
    } finally {
      codec?.dispose();
    }
    if (!mounted || request != _request) {
      image?.dispose();
      return;
    }
    if (_image == image) return;
    _image?.dispose();
    setState(() => _image = image);
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = HyperlaneSpMode.parse(
      SettingsScope.maybeOf(context)?.text(HyperlaneSpMode.key),
    );
    return AnimatedSwitcher(
      key: ObjectKey(_image),
      duration: Motion.of(context, const Duration(milliseconds: 240)),
      // 连点可能在上一次隧道退场前再次进入隧道，按过渡区分图层，仅绘制最近两层。
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [?previous.lastOrNull, ?current],
      ),
      child: RepaintBoundary(
        key: ValueKey(mode),
        child: CustomPaint(
          size: Size.infinite,
          painter: _LightTrails(mode, widget.ink, widget.frame, _image),
        ),
      ),
    );
  }
}

class _LightTrails extends CustomPainter {
  _LightTrails(this.mode, this.ink, this.frame, this.image)
    : super(repaint: frame.sky);

  final HyperlaneSpMode mode;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;
  final ui.Image? image;

  double get _drift => math.sin(frame.phase * .26) * .02;

  Paint _print(Size s, double x, double y, double alpha) {
    final art = image;
    final side = s.longestSide * (1.06 + .05 * frame.pulse + .044 * frame.bass);
    final origin = Offset(
      s.width * (.5 + x) - side / 2,
      s.height * (.5 + y) - side / 2,
    );
    final paint = Paint()..color = Colors.white.withValues(alpha: alpha);
    if (art == null) {
      return paint
        ..shader = ui.Gradient.linear(
          origin,
          origin + Offset(side, side),
          [ink.aura, ink.rim, ink.shade, ink.violet, ink.aura],
          const [0, .21, .48, .77, 1],
        );
    }
    final transform = Matrix4.identity()
      ..setEntry(0, 0, side / art.width)
      ..setEntry(1, 1, side / art.height)
      ..setEntry(0, 3, origin.dx)
      ..setEntry(1, 3, origin.dy);
    return paint
      ..shader = ui.ImageShader(
        art,
        TileMode.clamp,
        TileMode.clamp,
        transform.storage,
        filterQuality: FilterQuality.low,
      );
  }

  @override
  void paint(Canvas c, Size s) {
    if (s.isEmpty) return;
    final rect = Offset.zero & s;
    final tunnel = mode == HyperlaneSpMode.tunnel;
    c.save();
    c.clipRect(rect);
    final offset = _drift;
    if (mode == HyperlaneSpMode.echo) {
      c.drawRect(rect, _print(s, offset, 0, .60));
      c.drawRect(rect, _print(s, offset + .046 + frame.pulse * .04, .018, .32));
      c.drawRect(rect, _print(s, offset - .04, -.02, .19));
    } else {
      _glass(c, s, offset, tunnel);
    }
    c.drawRect(
      rect,
      Paint()
        ..color = (tunnel ? Color.lerp(ink.shade, ink.aura, .39)! : ink.shade)
            .withValues(alpha: tunnel ? .53 : .32),
    );
    if (tunnel) _tunnel(c, s);
    // 上下保留速度感，文字、歌词及按钮下压暗。
    final wide = s.width > s.height;
    c.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height), [
          ink.shade.withValues(alpha: tunnel ? .12 : .36),
          ink.shade.withValues(alpha: .07),
          ink.shade.withValues(alpha: .86),
          ink.shade.withValues(alpha: .84),
          ink.shade.withValues(alpha: tunnel ? .08 : .32),
        ], wide ? const [0, .12, .37, .65, 1] : const [0, .18, .49, .78, 1]),
    );
    c.restore();
  }

  void _glass(Canvas c, Size s, double offset, bool tunnel) {
    final panels = List.generate(4, (_) => Path());
    final edges = Path();
    for (var i = 0; i < 24; i++) {
      final x = s.width * (i * .068 + offset - .1);
      final end = x - .36 * s.width;
      final w = s.width * .067;
      panels[(i * 3 + i ~/ 4) % 4]
        ..moveTo(x, 0)
        ..lineTo(x + w, 0)
        ..lineTo(end + w, s.height)
        ..lineTo(end, s.height)
        ..close();
      edges
        ..moveTo(x, 0)
        ..lineTo(end, s.height);
    }
    for (var i = 0; i < panels.length; i++) {
      final d = (i - 1.5) * (.023 + .014 * frame.mid) + offset;
      c.drawPath(panels[i], _print(s, d, d * .7, tunnel ? .27 : .62));
    }
    c.drawPath(
      edges,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = ink.blue.withValues(
          alpha: (tunnel ? .06 : .16) + frame.high * .28,
        ),
    );
  }

  static final _noise = () {
    final random = math.Random(529);
    return List.generate(376 * 5, (_) => random.nextDouble());
  }();

  static final _rays = List.generate(376, (i) {
    final n = i * 5;
    final a = _noise[n + 3] * 1.6 - .8;
    final b = a + .002 + math.pow(_noise[n + 2], 3) * .081;
    final wall = i % 4 < 2 ? -.64 : .64;
    return (
      z: _noise[n],
      length: .06 + math.pow(_noise[n + 1], 3) * 1.9,
      x0: i.isEven ? a : wall,
      x1: i.isEven ? b : wall,
      y0: i.isEven ? wall : a,
      y1: i.isEven ? wall : b,
      fine: b - a < .007,
      band: (_noise[n + 4] * HyperlaneFrame.bands).floor(),
    );
  }, growable: false);

  // 从四周墙面投影到同一个消失点。按颜色与亮度合批绘制。
  void _tunnel(Canvas c, Size s) {
    final layers = List.generate(9, (_) => Path());
    final reflection = Path();
    final center = Offset(.5 + .045 * math.cos(frame.phase * .22), .5);
    final cx = center.dx * s.width, cy = center.dy * s.height;
    for (var i = 0; i < _rays.length; i++) {
      final ray = _rays[i];
      final distance = .35 + (ray.z - frame.travel) % 1 * 3.15;
      if (distance > 2.9) continue;
      final nx = s.width / distance, ny = s.height / distance;
      final fx = s.width / (distance + ray.length),
          fy = s.height / (distance + ray.length);
      final strength = ray.fine
          ? 2
          : frame.levels[ray.band] > .39
          ? 1
          : 0;
      (i % 7 == 0 ? reflection : layers[strength * 3 + i % 3])
        ..moveTo(cx + ray.x0 * nx, cy + ray.y0 * ny)
        ..lineTo(cx + ray.x1 * nx, cy + ray.y1 * ny)
        ..lineTo(cx + ray.x1 * fx, cy + ray.y1 * fy)
        ..lineTo(cx + ray.x0 * fx, cy + ray.y0 * fy)
        ..close();
    }
    c.drawPath(reflection, _print(s, -_drift, 0, .23 + .19 * frame.pulse));
    final colors = [ink.rim, ink.violet, ink.blue];
    for (var i = 0; i < layers.length; i++) {
      final alpha = const [.135, .31, .55][i ~/ 3] * (.88 + .39 * frame.pulse);
      c.drawPath(
        layers[i],
        Paint()..color = colors[i % 3].withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_LightTrails old) =>
      old.mode != mode ||
      old.image != image ||
      old.ink != ink ||
      old.frame != frame;
}
