import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/echo_haptics.dart';
import '../../../design/motion.dart';
import 'hub_widgets.dart';

/// 连上电脑的那一刻，一段安静的「回声」：
///
/// 1. 连接中的圆形图标带着回弹裂成手机和电脑两端；
/// 2. 手机向电脑发出三道细声波弧，电脑随后回应三道；
/// 3. 一根细线从两端向中间伸出并合上；
/// 4. 合上时细线和两端的细环转绿，中点弹出对勾，向外漾开一圈细环；
/// 5. 标题浮上来。
///
/// 连上之前只用前景色，绿色只出现在连上的那一下。不用辉光、模糊和粒子。
/// 布局与连接中的占位（84 高的图标区、标题、副标题）一致，交叉淡入时图标原地裂开。
/// 播完再停 [hold]，然后调用 [onFinished]，由调用方换成正式内容。
class LinkEstablished extends StatefulWidget {
  const LinkEstablished({
    super.key,
    required this.peerIcon,
    required this.title,
    required this.subtitle,
    this.onFinished,
    this.hold = const Duration(milliseconds: 700),
  });

  static const duration = Duration(milliseconds: 1800);

  final IconData peerIcon;
  final String title, subtitle;
  final VoidCallback? onFinished;
  final Duration hold;

  @override
  State<LinkEstablished> createState() => _LinkEstablishedState();
}

class _LinkEstablishedState extends State<LinkEstablished>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this)
    ..addListener(_onTick)
    ..addStatusListener(_onStatus);
  bool _buzzed = false;
  bool _started = false;

  /// 动画本身占总时长的比例；其余是播完后的停留。停留也走控制器，
  /// 不另起计时器，离屏时随 TickerMode 一起暂停。
  double _share = 1;

  static const _split = Interval(0, .26, curve: Motion.spring);
  static const _waves = Interval(.08, .55);
  static const _line = Interval(.46, .66, curve: Curves.easeInOutCubic);
  static const _arrive = Interval(.62, .8, curve: Curves.easeOutCubic);
  static const _badge = Interval(.64, .84, curve: Motion.spring);
  static const _tick = Interval(.7, .88, curve: Curves.easeOutCubic);
  static const _ripple = Interval(.66, 1, curve: Curves.easeOutCubic);
  static const _text = Interval(.62, .92, curve: Motion.emphasized);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final anim = Motion.of(context, LinkEstablished.duration);
    final total = anim + widget.hold;
    _share = total == Duration.zero
        ? 1
        : anim.inMicroseconds / total.inMicroseconds;
    if (total == Duration.zero) {
      _c.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    } else {
      _c.duration = total;
      _c.forward();
    }
  }

  /// 动画进度 0–1；减弱动画时直接是终帧。
  double get _t => _share == 0 ? 1 : (_c.value / _share).clamp(0.0, 1.0);

  void _onTick() {
    if (!_buzzed && _t >= _arrive.begin) {
      _buzzed = true;
      EchoHaptics.lightImpact(context);
    }
  }

  void _onStatus(AnimationStatus s) {
    if (s == AnimationStatus.completed) _finish();
  }

  void _finish() {
    if (mounted) widget.onFinished?.call();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _t;
        final text = _text.transform(t);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 84,
              width: double.infinity,
              child: _Stage(
                frame: _Frame(
                  split: _split.transform(t),
                  waves: _waves.transform(t),
                  line: _line.transform(t),
                  arrive: _arrive.transform(t),
                  badge: _badge.transform(t),
                  tick: _tick.transform(t),
                  ripple: _ripple.transform(t),
                ),
                peerIcon: widget.peerIcon,
              ),
            ),
            const SizedBox(height: 14),
            Opacity(
              opacity: text.clamp(0, 1),
              child: Transform.translate(
                offset: Offset(0, 8 * (1 - text)),
                child: Column(
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: c.fg,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.subtitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: c.fg2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 一帧里各段的进度，都是 0–1（回弹曲线会略超 1）。
@immutable
class _Frame {
  const _Frame({
    required this.split,
    required this.waves,
    required this.line,
    required this.arrive,
    required this.badge,
    required this.tick,
    required this.ripple,
  });

  final double split, waves, line, arrive, badge, tick, ripple;

  @override
  bool operator ==(Object other) =>
      other is _Frame &&
      other.split == split &&
      other.waves == waves &&
      other.line == line &&
      other.arrive == arrive &&
      other.badge == badge &&
      other.tick == tick &&
      other.ripple == ripple;

  @override
  int get hashCode =>
      Object.hash(split, waves, line, arrive, badge, tick, ripple);
}

class _Stage extends StatelessWidget {
  const _Stage({required this.frame, required this.peerIcon});

  final _Frame frame;
  final IconData peerIcon;

  static const _node = 48.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final f = frame;
    return LayoutBuilder(
      builder: (context, box) {
        final cx = box.maxWidth / 2;
        final spread = math.min(80.0, cx - _node / 2 - 8) * f.split;
        // 合上时两端轻轻一跳。
        final beat = 1 + .05 * math.sin(math.pi * f.arrive);
        Widget node(IconData icon, double x, double opacity) => Positioned(
          left: x - _node / 2,
          top: 42 - _node / 2,
          child: Opacity(
            opacity: opacity.clamp(0, 1),
            child: Transform.scale(
              scale: beat,
              child: Container(
                width: _node,
                height: _node,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.fg.withValues(alpha: .07),
                  border: Border.all(
                    color: hubOnline.withValues(alpha: f.arrive),
                    width: 1.5,
                  ),
                ),
                child: Icon(icon, size: 24, color: c.fg),
              ),
            ),
          ),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _EchoPainter(
                  frame: f,
                  from: cx - spread,
                  to: cx + spread,
                  radius: _node / 2,
                  ink: c.fg,
                ),
              ),
            ),
            // 手机从电脑身后滑出，所以先画。
            node(Icons.smartphone_rounded, cx - spread, f.split * 1.8),
            node(peerIcon, cx + spread, 1),
          ],
        );
      },
    );
  }
}

class _EchoPainter extends CustomPainter {
  _EchoPainter({
    required this.frame,
    required this.from,
    required this.to,
    required this.radius,
    required this.ink,
  });

  final _Frame frame;
  final double from, to, radius;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame;
    final y = size.height / 2;
    final start = from + radius + 5;
    final end = to - radius - 5;
    if (end - start <= 8) return;
    final mid = Offset((from + to) / 2, y);

    _waves(canvas, y, (end - start) / 2);
    if (f.line > 0) _line(canvas, y, start, end, mid);
    if (f.ripple > 0 && f.ripple < 1) {
      canvas.drawCircle(
        mid,
        10 + 26 * f.ripple,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = hubOnline.withValues(alpha: .45 * (1 - f.ripple)),
      );
    }
    if (f.badge > 0) _badge(canvas, mid);
  }

  /// 两端互发的细声波弧：手机先发，电脑晚一点回应，走到中间淡出。
  void _waves(Canvas canvas, double y, double half) {
    final w = frame.waves;
    if (w <= 0 || w >= 1) return;
    void emit(double cx, bool right, double delay) {
      for (var i = 0; i < 3; i++) {
        final p = ((w - delay - i * .13) / .5).clamp(0.0, 1.0);
        if (p <= 0 || p >= 1) continue;
        final r = radius + 5 + (half + 4) * Curves.easeOutCubic.transform(p);
        canvas.drawArc(
          Rect.fromCircle(center: Offset(cx, y), radius: r),
          (right ? 0 : math.pi) - .5,
          1,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..strokeCap = StrokeCap.round
            ..color = ink.withValues(alpha: .38 * math.sin(math.pi * p)),
        );
      }
    }

    emit(from, true, 0);
    emit(to, false, .1);
  }

  /// 从两端向中间伸出的细线，合上后转绿。
  void _line(Canvas canvas, double y, double start, double end, Offset mid) {
    final f = frame;
    final reach = (mid.dx - start) * f.line;
    if (reach < 2) return;
    final paint = Paint()
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..color = Color.lerp(ink.withValues(alpha: .3), hubOnline, f.arrive)!;
    canvas.drawLine(Offset(start, y), Offset(start + reach, y), paint);
    canvas.drawLine(Offset(end, y), Offset(end - reach, y), paint);
  }

  /// 中点的对勾：实心绿圆，白色对勾一笔画出。
  void _badge(Canvas canvas, Offset mid) {
    final f = frame;
    canvas.drawCircle(mid, 10 * f.badge, Paint()..color = hubOnline);
    if (f.tick <= 0) return;
    final path = Path()
      ..moveTo(mid.dx - 4.2, mid.dy + .3)
      ..lineTo(mid.dx - 1.3, mid.dy + 3.2)
      ..lineTo(mid.dx + 4.4, mid.dy - 2.9);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * f.tick),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFFFFFFFF),
    );
  }

  @override
  bool shouldRepaint(_EchoPainter old) =>
      old.frame != frame || old.from != from || old.to != to || old.ink != ink;
}

/// 设备图标：笔记本、平板手机，其余按台式电脑。
IconData linkPeerIcon(String kind) => switch (kind) {
  'laptop' => Icons.laptop_mac_rounded,
  'phone' => Icons.tablet_android_rounded,
  _ => Icons.desktop_windows_rounded,
};
