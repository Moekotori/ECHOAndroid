import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/glass.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';

/// USB 独占时音量键不走系统音量条，由状态栏下方这枚玻璃胶囊回显。
class UsbVolumeHud extends StatefulWidget {
  const UsbVolumeHud({super.key, required this.events, required this.child});

  final Stream<UsbVolumeKeyEvent>? events;
  final Widget child;

  @override
  State<UsbVolumeHud> createState() => _UsbVolumeHudState();
}

/// 玻璃从中间一粒小胶囊舒展开，略带越过；收起临界阻尼，不回弹。
/// 进度条临界阻尼跟手，不过冲；顶到头时只有玻璃朝那一侧像橡皮一样鼓一下，文字不变形。
const _enter = SpringDescription(mass: 1, stiffness: 300, damping: 24);
const _leave = SpringDescription(mass: 1, stiffness: 360, damping: 38);
const _follow = SpringDescription(mass: 1, stiffness: 520, damping: 46);
const _rubber = SpringDescription(mass: 1, stiffness: 560, damping: 20);

/// 两次按键间隔短于这个值就当作长按连发：数字滚得更快、更短。
const _repeat = Duration(milliseconds: 140);
const _tolerance = Tolerance(distance: .001, velocity: .01);

/// 最低一档（-58 dB）之下只剩静音。
double _fraction(UsbVolumeKeyEvent event) =>
    event.muted ? 0 : (((event.db ?? 0) + 60) / 60).clamp(0.0, 1.0);

class _UsbVolumeHudState extends State<UsbVolumeHud>
    with TickerProviderStateMixin {
  StreamSubscription<UsbVolumeKeyEvent>? _subscription;
  UsbVolumeKeyEvent? _event;
  Timer? _hide;
  bool _shown = false;
  bool _rising = true;
  bool _quick = false;
  final _sinceLast = Stopwatch();

  /// 0 隐藏，1 完全出现。
  late final _presence = AnimationController.unbounded(vsync: this);

  /// 进度条比例，0 静音，1 为 0 dB。
  late final _level = AnimationController.unbounded(vsync: this);

  /// 正值向右拉长，负值向左拉长，静止为 0。
  late final _stretch = AnimationController.unbounded(vsync: this);

  /// 锁定时左右轻摇一下。
  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );

  late final _motion = Listenable.merge([_presence, _shake]);

  @override
  void initState() {
    super.initState();
    _subscription = widget.events?.listen(_show);
  }

  bool get _still => Motion.reduced(context);
  bool get _calm => MotionPreference.calmOf(context);

  void _spring(
    AnimationController controller,
    SpringDescription spring,
    double target, {
    double? velocity,
  }) {
    if (_still) {
      controller.value = target;
      return;
    }
    controller.animateWith(
      SpringSimulation(
        spring,
        controller.value,
        target,
        velocity ?? controller.velocity,
        tolerance: _tolerance,
      ),
    );
  }

  void _show(UsbVolumeKeyEvent event) {
    final previous = _event;
    _hide?.cancel();
    final target = _fraction(event);
    final continuing = _shown && previous != null && !previous.locked;
    final quick = _sinceLast.isRunning && _sinceLast.elapsed < _repeat;
    _sinceLast
      ..reset()
      ..start();
    setState(() {
      _quick = quick;
      if (continuing && !event.locked) {
        final before = _fraction(previous);
        if (target != before) _rising = target > before;
      }
      _event = event;
    });
    if (event.locked) {
      if (!_still) _shake.forward(from: 0);
    } else if (!continuing) {
      _level.value = target;
    } else {
      _spring(_level, _follow, target);
      // 已在 0 dB 还按加、已静音还按减：读数不变，胶囊朝那一侧弹一下。
      final pinned = previous.muted == event.muted && previous.db == event.db;
      if (pinned && !_calm && (target == 1 || target == 0)) {
        _spring(_stretch, _rubber, 0, velocity: target == 1 ? 9 : -9);
      }
    }
    _shown = true;
    _spring(_presence, _calm ? _leave : _enter, 1);
    _hide = Timer(Duration(milliseconds: event.locked ? 2600 : 1600), () {
      if (!mounted) return;
      _shown = false;
      _spring(_presence, _leave, 0);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _subscription?.cancel();
    _presence.dispose();
    _level.dispose();
    _stretch.dispose();
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final event = _event;
    return Stack(
      children: [
        widget.child,
        if (event != null)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 6,
            left: 16,
            right: 16,
            child: IgnorePointer(
              child: Center(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _motion,
                    builder: (context, child) {
                      final t = _presence.value;
                      // 完全收起后不再绘制，玻璃也不再采样背后。
                      if (t < .002 && !_shown) return const SizedBox.shrink();
                      final shake =
                          math.sin(_shake.value * math.pi * 5) *
                          (1 - _shake.value) *
                          7;
                      // 只在最初和最后一小段淡入淡出，其余时间完全不透明，不额外开图层。
                      return Opacity(
                        opacity: (t * 3).clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(shake, (1 - t) * -12),
                          child: child,
                        ),
                      );
                    },
                    child: _Pill(
                      event: event,
                      level: _level,
                      presence: _presence,
                      stretch: _stretch,
                      rising: _rising,
                      quick: _quick,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.event,
    required this.level,
    required this.presence,
    required this.stretch,
    required this.rising,
    required this.quick,
  });

  final UsbVolumeKeyEvent event;
  final Animation<double> level;
  final Animation<double> presence;
  final Animation<double> stretch;
  final bool rising;
  final bool quick;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final db = event.db ?? 0;
    final digits = db == 0
        ? '0'
        : '−${(-db).toStringAsFixed(db == db.roundToDouble() ? 0 : 1)}';
    final device = event.device;
    final source = device == null || device.isEmpty ? 'USB' : 'USB · $device';
    final spoken = event.locked
        ? '${l10n.usbVolumeLockedTitle}. ${l10n.usbVolumeLocked}'
        : '${l10n.usbVolume} ${event.muted ? l10n.usbVolumeMuted : '$digits dB'}';
    final caption = TextStyle(
      fontSize: 10.5,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: .2,
      color: c.fg2,
    );

    final Widget body = event.locked
        ? Row(
            key: const ValueKey('locked'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_rounded, size: 17, color: c.fg),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.usbVolumeLockedTitle,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: c.fg,
                      ),
                    ),
                    Text(
                      l10n.usbVolumeLocked,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: caption.copyWith(fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ],
          )
        : Row(
            key: const ValueKey('level'),
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: level,
                builder: (context, _) => _Speaker(
                  level: level.value.clamp(0.0, 1.0),
                  muted: event.muted,
                  color: c.fg,
                ),
              ),
              const SizedBox(width: 13),
              SizedBox(
                width: 132,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: caption,
                    ),
                    const SizedBox(height: 6),
                    AnimatedBuilder(
                      animation: level,
                      builder: (context, _) => _Track(
                        level: level.value.clamp(0.0, 1.0),
                        muted: event.muted,
                        color: c.fg,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: 52,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: _Readout(
                    text: event.muted ? l10n.usbVolumeMuted : digits,
                    unit: !event.muted,
                    rising: rising,
                    quick: quick,
                    color: c.fg,
                    unitStyle: caption,
                  ),
                ),
              ),
            ],
          );

    return Semantics(
      liveRegion: true,
      label: spoken,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: AnimatedBuilder(
              animation: Listenable.merge([presence, stretch]),
              builder: (context, content) {
                final t = presence.value;
                final open = t.clamp(0.0, 1.08);
                // 回弹时只有那一侧的玻璃边鼓出去，文字原地不动。
                final pull = stretch.value * 24;
                // 玻璃轮廓本身从中间展开：内容按原尺寸居中，被玻璃裁出；
                // 文字等玻璃几乎展开才淡入，收起时先淡出，任何时候都不缩放变形。
                return Transform.translate(
                  offset: Offset(pull / 2, 0),
                  child: GlassSurface(
                    radius: 23,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: pull < 0 ? -pull : 0,
                        right: pull > 0 ? pull : 0,
                      ),
                      child: ClipRect(
                        child: Align(
                          widthFactor: lerpDouble(.24, 1, open),
                          heightFactor: lerpDouble(.74, 1, open.clamp(0, 1)),
                          child: Opacity(
                            opacity: ((t - .7) / .25).clamp(0.0, 1.0),
                            child: content,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: AnimatedSize(
                duration: Motion.of(context, Motion.medium),
                curve: Motion.emphasized,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 9, 17, 9),
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.medium),
                    switchInCurve: Motion.emphasized,
                    switchOutCurve: Curves.easeOut,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [...previous, ?current],
                    ),
                    child: body,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 读数换值时上下滚动：加音量从下往上，减音量从上往下。
class _Readout extends StatelessWidget {
  const _Readout({
    required this.text,
    required this.unit,
    required this.rising,
    required this.quick,
    required this.color,
    required this.unitStyle,
  });

  final String text;
  final bool unit;
  final bool rising;

  /// 长按连发时滚得更快、更短，不会叠出一串残影。
  final bool quick;
  final Color color;
  final TextStyle unitStyle;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: unit ? 17 : 14,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: -.2,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return ClipRect(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          AnimatedSwitcher(
            duration: Motion.of(
              context,
              Duration(milliseconds: quick ? 90 : 200),
            ),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, animation) {
              final incoming = child.key == ValueKey(text);
              final distance = quick ? .3 : .55;
              final from =
                  (rising ? distance : -distance) * (incoming ? 1 : -1);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(
                    begin: Offset(0, from),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            // 只留最近一个旧数字在退场，连按时不会叠成一摞。
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerRight,
              children: [?previous.lastOrNull, ?current],
            ),
            child: Text(text, key: ValueKey(text), style: style),
          ),
          if (unit) ...[const SizedBox(width: 2), Text('dB', style: unitStyle)],
        ],
      ),
    );
  }
}

/// 细进度：底轨极淡，填充自左向右由浅到实，端头一点柔光。
class _Track extends StatelessWidget {
  const _Track({required this.level, required this.muted, required this.color});

  final double level;
  final bool muted;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 4,
    child: CustomPaint(
      painter: _TrackPainter(level: level, muted: muted, color: color),
    ),
  );
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter({
    required this.level,
    required this.muted,
    required this.color,
  });

  final double level;
  final bool muted;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, r),
      Paint()..color = color.withValues(alpha: muted ? .08 : .13),
    );
    if (level <= 0) return;
    final width = math.max(size.height, size.width * level);
    final fill = Rect.fromLTWH(0, 0, width, size.height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(fill.inflate(.5), r),
      Paint()
        ..color = color.withValues(alpha: .28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(fill, r),
      Paint()
        ..shader = LinearGradient(
          colors: [color.withValues(alpha: .55), color],
        ).createShader(fill),
    );
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.level != level || old.muted != muted || old.color != color;
}

/// 自绘喇叭：三道声波随音量依次亮起，静音时声波褪去、斜线划过。
class _Speaker extends StatelessWidget {
  const _Speaker({
    required this.level,
    required this.muted,
    required this.color,
  });

  final double level;
  final bool muted;
  final Color color;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: muted ? 1 : 0),
    duration: Motion.of(context, Motion.medium),
    curve: Motion.emphasized,
    builder: (context, mute, _) => CustomPaint(
      size: const Size(22, 20),
      painter: _SpeakerPainter(level: level, mute: mute, color: color),
    ),
  );
}

class _SpeakerPainter extends CustomPainter {
  const _SpeakerPainter({
    required this.level,
    required this.mute,
    required this.color,
  });

  final double level;
  final double mute;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final body = Path()
      ..moveTo(1.5, cy - 3)
      ..lineTo(4.5, cy - 3)
      ..lineTo(9, cy - 7)
      ..lineTo(9, cy + 7)
      ..lineTo(4.5, cy + 3)
      ..lineTo(1.5, cy + 3)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      body,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round,
    );
    final wave = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    const radii = [4.0, 7.5, 11.0];
    const from = [0.0, .3, .65];
    for (var i = 0; i < 3; i++) {
      final shown = ((level - from[i]) / .12).clamp(0.0, 1.0) * (1 - mute);
      if (shown <= 0) continue;
      wave.color = color.withValues(alpha: shown);
      canvas.drawArc(
        Rect.fromCircle(center: Offset(9.5, cy), radius: radii[i]),
        -math.pi / 4,
        math.pi / 2,
        false,
        wave,
      );
    }
    if (mute > 0) {
      final start = Offset(13, cy - 4);
      final end = Offset(13 + 8 * mute, cy - 4 + 8 * mute);
      canvas.drawLine(start, end, wave..color = color);
      final mirrorStart = Offset(21, cy - 4);
      final mirrorEnd = Offset(21 - 8 * mute, cy - 4 + 8 * mute);
      canvas.drawLine(mirrorStart, mirrorEnd, wave);
    }
  }

  @override
  bool shouldRepaint(_SpeakerPainter old) =>
      old.level != level || old.mute != mute || old.color != color;
}
