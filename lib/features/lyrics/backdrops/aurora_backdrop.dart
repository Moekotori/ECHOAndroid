import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/grain.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../lyrics_backdrop.dart';
import '../lyrics_surface.dart';
import 'cover_palette.dart';

/// 流光：从封面取四种颜色，按深浅分成深底、中调、亮调、光四层，在整个播放页后面
/// 融成持续流动的网格渐变（类似 Apple Music）。
///
/// 由 `shaders/aurora_mesh.frag` 逐像素计算：六团色块游动、整片场慢慢摆转、两层坐标扭曲让交界像液体卷动，
/// 混色后补回彩度（互补色交界不发灰），按柔和曲线压亮度保证白字可读。着色器加载失败时退回几团径向渐变。
/// 播放时色块一圈约二十秒，换句轻轻胀一下。暂停后减速到静止，换色结束时停表。
/// 完整动效约 30 fps，减弱约 15 fps。关闭动画或页面被盖住时停表。
class AuroraBackdrop extends LyricsBackdrop {
  const AuroraBackdrop();

  /// 背景总是偏暗的彩色，控件统一用白色系，不随应用深浅色。
  static const chrome = EchoColors(
    brightness: Brightness.dark,
    bg: Color(0xFF15111C),
    surface: Color(0x24FFFFFF),
    surfaceHigh: Color(0x33FFFFFF),
    fg: Color(0xFFFFFFFF),
    fg2: Color(0xB8FFFFFF),
    fg3: Color(0x80FFFFFF),
    line: Color(0x1FFFFFFF),
    hair: Color(0x2EFFFFFF),
    glass: Color(0x2EFFFFFF),
    glassLine: Color(0x24FFFFFF),
    dockShadow: Color(0x66000000),
  );

  @override
  bool get coversPlayer => true;

  @override
  LyricsSurface surface(EchoColors colors, double hue) => LyricsSurface(
    ink: const Color(0xFFFFFFFF),
    dim: const Color(0xFFFFFFFF),
    accent: HSLColor.fromAHSL(1, hue % 360, .9, .82).toColor(),
    chrome: chrome,
  );

  @override
  Widget build(BuildContext context, LyricsBackdropScene scene) =>
      IgnorePointer(child: _AuroraField(scene: scene));
}

class _AuroraField extends StatefulWidget {
  const _AuroraField({required this.scene});
  final LyricsBackdropScene scene;

  @override
  State<_AuroraField> createState() => _AuroraFieldState();
}

class _AuroraFieldState extends State<_AuroraField> with VisualTicks {
  final _field = _Field();
  VisualRate _rate = VisualRate.motion;
  bool _animate = false;

  /// 0 停住，1 正常流速；跟随播放状态缓动，不突然停。
  double _speed = 1;

  /// 网格渐变着色器；加载完成前和加载失败时用径向渐变画。
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    Grain.ensure();
    unawaited(
      _MeshShader.program.then((program) {
        if (!mounted || program == null) return;
        setState(() => _shader = program.fragmentShader());
      }),
    );
    _field.setColors(CoverPalette.fromHue(widget.scene.cover.hue), now: true);
    _loadPalette();
    widget.scene.line.addListener(_onLine);
    _speed = widget.scene.playing ? 1 : 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rate = VisualRate.animation(context);
    _animate = !Motion.reduced(context) && TickerMode.valuesOf(context).enabled;
    if (!_animate) {
      visualRate = null;
      _speed = widget.scene.playing ? 1 : 0;
      _field
        ..clearKick()
        ..blend = 1
        ..notify();
    } else {
      _startIfNeeded();
    }
  }

  bool get _moving =>
      widget.scene.playing || _speed > 0 || _field.kicking || _field.blend < 1;

  void _startIfNeeded() {
    visualRate = _animate && _moving ? _rate : null;
  }

  @override
  void didUpdateWidget(_AuroraField old) {
    super.didUpdateWidget(old);
    if (old.scene.line != widget.scene.line) {
      old.scene.line.removeListener(_onLine);
      widget.scene.line.addListener(_onLine);
    }
    if (old.scene.cover != widget.scene.cover) {
      _setColors(CoverPalette.fromHue(widget.scene.cover.hue));
      _loadPalette();
    }
    if (old.scene.playing != widget.scene.playing) _startIfNeeded();
  }

  void _loadPalette() {
    final cover = widget.scene.cover;
    unawaited(
      CoverPalette.of(cover).then((colors) {
        if (!mounted || colors == null || widget.scene.cover != cover) return;
        _setColors(colors);
      }),
    );
  }

  /// 暂停时换歌也能渐变到新封面，关闭动画时直接换色。
  void _setColors(List<Color> colors) {
    _field.setColors(colors, now: !_animate);
    if (_animate) {
      _startIfNeeded();
    } else {
      _field.notify();
    }
  }

  void _onLine() {
    if (_animate && widget.scene.playing) _field.pulse();
  }

  @override
  void onVisualTick(Duration delta) {
    final dt = delta.inMicroseconds / 1000;
    _speed = widget.scene.playing
        ? math.min(1.0, _speed + dt / 900)
        : math.max(0.0, _speed - dt / 900);
    _field
      ..phase += dt / 1000 * 1.25 * _speed
      ..advanceKick(dt)
      ..blend = math.min(1, _field.blend + dt / 1400)
      ..notify();
    if (!_moving) visualRate = null;
  }

  @override
  void dispose() {
    widget.scene.line.removeListener(_onLine);
    _shader?.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    return RepaintBoundary(
      child: CustomPaint(
        painter: shader == null
            ? _AuroraPainter(_field)
            : _MeshPainter(_field, shader),
        size: Size.infinite,
      ),
    );
  }
}

/// 着色器程序全应用只加载一次。
abstract final class _MeshShader {
  static final Future<ui.FragmentProgram?> program =
      ui.FragmentProgram.fromAsset(
        'shaders/aurora_mesh.frag',
      ).then<ui.FragmentProgram?>((p) => p, onError: (Object _) => null);
}

/// 着色器版：一次 drawRect，逐像素在 GPU 上混色，不做模糊。
class _MeshPainter extends CustomPainter {
  _MeshPainter(this.field, this.shader) : super(repaint: field);
  final _Field field;
  final ui.FragmentShader shader;

  // 六个色点的中心、振幅、频率和初相位。纵坐标以半屏高度为单位。
  static const _paths = [
    (-.20, .42, .30, .18, .21, .17, 0.0),
    (.28, .86, .26, .14, .17, .26, 2.1),
    (.30, -.42, .34, .20, .24, .19, 4.2),
    (-.24, -.70, .30, .18, .15, .23, 1.3),
    (-.10, -.08, .40, .30, .19, .13, 5.6),
    (.10, .30, .34, .24, .27, .16, 3.4),
  ];

  // 每个 vec4 存 RGB 和彩度。两团过渡色也在这里混合，每帧只算一次。
  void _setColor(int slot, Color a, [Color? b, double t = 0]) {
    final r = b == null ? a.r : a.r + (b.r - a.r) * t;
    final g = b == null ? a.g : a.g + (b.g - a.g) * t;
    final blue = b == null ? a.b : a.b + (b.b - a.b) * t;
    final max = math.max(r, math.max(g, blue));
    final min = math.min(r, math.min(g, blue));
    shader
      ..setFloat(slot, r)
      ..setFloat(slot + 1, g)
      ..setFloat(slot + 2, blue)
      ..setFloat(slot + 3, max - min);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final colors = field.colors;
    if (colors.isEmpty || size.isEmpty) return;
    final t = field.phase;
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, t)
      ..setFloat(3, field.kick);
    for (var i = 0; i < 4; i++) {
      _setColor(4 + i * 4, colors[i]);
    }
    _setColor(20, colors[1], colors[2], .5 + .5 * math.sin(t * .11));
    _setColor(24, colors[0], colors[1], .5 + .5 * math.cos(t * .09));
    final halfHeight = .5 * size.height / size.width;
    for (var i = 0; i < _paths.length; i++) {
      final (x, y, dx, dy, fx, fy, seed) = _paths[i];
      shader
        ..setFloat(28 + i * 2, x + dx * math.sin(t * fx + seed))
        ..setFloat(
          29 + i * 2,
          halfHeight * (y + dy * math.cos(t * fy + seed * 1.7)),
        );
    }
    final angle = .35 * math.sin(t * .071) + t * .018;
    shader
      ..setFloat(40, math.cos(angle))
      ..setFloat(41, math.sin(angle));
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_MeshPainter old) =>
      old.field != field || old.shader != shader;
}

/// 背景的可变状态，画笔据此重绘。
class _Field extends ChangeNotifier {
  List<Color> _from = const [], _to = const [];
  double phase = 0, kick = 0, _kickImpulse = 0, blend = 1;

  bool get kicking => kick > 0.001 || _kickImpulse > 0.001;

  void pulse() {
    _kickImpulse = 1;
  }

  void clearKick() {
    kick = 0;
    _kickImpulse = 0;
  }

  /// 换句脉冲采用平滑起落包络（200ms 起势 + 900ms 衰减），避免单帧从 0 跳到 1
  /// 导致背景色块突兀跳变或连续换句时反复重新晕染。
  void advanceKick(double dtMs) {
    if (!kicking) {
      kick = 0;
      _kickImpulse = 0;
      return;
    }
    _kickImpulse = math.max(0.0, _kickImpulse - dtMs / 900);
    final alpha = 1 - math.exp(-dtMs / 200);
    kick += (_kickImpulse - kick) * alpha;
    if (!kicking) {
      kick = 0;
      _kickImpulse = 0;
    }
  }

  /// 颜色先排成由深到亮的四层，着色器按层安排位置；渐变时同一层对同一层过渡。
  void setColors(List<Color> colors, {bool now = false}) {
    final layered = CoverPalette.layered(colors);
    _from = now || _to.isEmpty ? layered : this.colors;
    _to = layered;
    blend = now ? 1 : 0;
  }

  List<Color> get colors {
    if (blend >= 1) return _to;
    final t = Curves.easeInOut.transform(blend);
    return [
      for (var i = 0; i < _to.length; i++)
        Color.lerp(_from[i % _from.length], _to[i], t)!,
    ];
  }

  void notify() => notifyListeners();
}

/// 退路：几团径向渐变叠成的流光，着色器不可用时使用。
class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.field)
    : super(repaint: Listenable.merge([field, Grain.image]));
  final _Field field;

  /// 每团光：基准位置（相对宽高）、半径（相对长边）、取第几层颜色（0 最深）、游动频率。
  /// 亮的在上半页，深的沉在底部。
  static const _blobs = [
    (.12, .12, .62, 2, .9, 1.1),
    (.92, .26, .56, 1, 1.2, .8),
    (.22, .58, .60, 1, .7, 1.3),
    (.84, .80, .58, 0, 1.05, .95),
    (.40, .96, .50, 0, 1.3, .7),
  ];

  /// 亮色高光团，用滤色叠上去，给背景一点透光感。
  static const _sheen = (.62, .40, .44, 3, 1.5, 1.15);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final colors = field.colors;
    if (colors.isEmpty) return;
    final side = size.longestSide;
    // 径向渐变版按约半分钟一圈游动。
    final ph = field.phase * .18;
    final kick = field.kick;

    // 底色：最深的一层再压暗，不留死黑。
    canvas.drawRect(
      rect,
      Paint()..color = Color.lerp(colors[0], const Color(0xFF05040A), .45)!,
    );

    // 整片光斑绕中心极慢地转，再各自沿李萨如轨迹游动。
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..rotate(math.sin(ph * .35) * .5)
      ..translate(-size.width / 2, -size.height / 2);
    for (var i = 0; i <= _blobs.length; i++) {
      final sheen = i == _blobs.length;
      final (bx, by, r, ci, fx, fy) = sheen ? _sheen : _blobs[i];
      final c = colors[ci % colors.length];
      final center = Offset(
        size.width * (bx + .24 * math.sin(ph * fx + i * 1.7)),
        size.height * (by + .16 * math.cos(ph * fy + i * 2.3)),
      );
      final radius =
          side * r * (1 + .07 * kick) * (1 + .06 * math.sin(ph * 1.3 + i));
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..blendMode = sheen ? BlendMode.screen : BlendMode.srcOver
          ..shader = RadialGradient(
            colors: [
              c.withValues(alpha: sheen ? .62 + .2 * kick : .95),
              c.withValues(alpha: sheen ? .22 : .58),
              c.withValues(alpha: 0),
            ],
            stops: const [0, .38, 1],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    canvas.restore();

    // 压暗：上浅下深，底部控件和歌词都要白字可读。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x1A000000), Color(0x2E000000), Color(0x6B000000)],
          stops: [0, .5, 1],
        ).createShader(rect),
    );
    Grain.paint(canvas, rect, opacity: .1);
  }

  @override
  bool shouldRepaint(_AuroraPainter old) => old.field != field;
}
