import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/single_pointer_guard.dart';

/// 滚筒调谐刻度：刻度画在一只横放的圆筒上，越靠两侧越密越淡。
/// 每台占一格，左右拖动换台，松手吸附到最近一台；点刻度直接跳过去。
class TunerDial extends StatefulWidget {
  const TunerDial({
    super.key,
    required this.marks,
    required this.index,
    required this.accent,
    required this.onTuned,
  });

  final List<String> marks;
  final int index;
  final Color accent;

  /// 为空时只显示、不能拖动换台。
  final ValueChanged<int>? onTuned;

  static const slot = 104.0;

  @override
  State<TunerDial> createState() => _TunerDialState();
}

class _TunerDialState extends State<TunerDial>
    with SingleTickerProviderStateMixin {
  late final _pos = AnimationController.unbounded(
    vsync: this,
    value: math.max(widget.index, 0).toDouble(),
  );
  var _dragging = false;
  var _blocked = false;

  int get _last => math.max(widget.marks.length - 1, 0);

  @override
  void didUpdateWidget(TunerDial old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index ||
        !listEquals(old.marks, widget.marks) ||
        widget.onTuned == null && old.onTuned != null) {
      _abort();
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  void _settle(int target) => _pos.animateTo(
    target.toDouble(),
    duration: const Duration(milliseconds: 460),
    curve: Curves.easeOutCubic,
  );

  void _abort() {
    _blocked = true;
    _dragging = false;
    _settle(widget.index.clamp(0, _last));
  }

  void _pick(int target) {
    if (_blocked) return;
    _settle(target);
    if (target != widget.index) widget.onTuned?.call(target);
  }

  void _drag(DragUpdateDetails d) {
    if (!_dragging) return;
    final before = _pos.value.round();
    _pos.value = (_pos.value - d.delta.dx / TunerDial.slot).clamp(
      -.35,
      _last + .35,
    );
    if (_pos.value.round() != before) EchoHaptics.selectionClick(context);
  }

  void _release(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final fling = (-(d.primaryVelocity ?? 0) / TunerDial.slot * .18).clamp(
      -2.0,
      2.0,
    );
    _pick((_pos.value + fling).round().clamp(0, _last));
  }

  void _tap(TapUpDetails d, double width) {
    // 圆筒投影的反算：屏幕横坐标 → 圆筒上的弧长。
    final r = width * _DialPainter.radius;
    final s = ((d.localPosition.dx - width / 2) / r).clamp(-.99, .99);
    final along = math.asin(s) * r / TunerDial.slot;
    _pick((_pos.value + along).round().clamp(0, _last));
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final enabled = widget.onTuned != null && widget.marks.length > 1;
    return SinglePointerGuard(
      onBegin: () => _blocked = false,
      onAbort: _abort,
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: !enabled
              ? null
              : (_) {
                  if (_blocked) return;
                  _dragging = true;
                  _pos.stop();
                },
          onHorizontalDragUpdate: enabled ? _drag : null,
          onHorizontalDragEnd: enabled ? _release : null,
          onHorizontalDragCancel: () {
            if (_dragging) _abort();
          },
          onTapUp: enabled ? (d) => _tap(d, box.maxWidth) : null,
          child: SizedBox(
            height: 86,
            width: double.infinity,
            child: CustomPaint(
              painter: _DialPainter(
                position: _pos,
                marks: widget.marks,
                accent: widget.accent,
                ink: c.fg,
                label: c.fg3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter({
    required this.position,
    required this.marks,
    required this.accent,
    required this.ink,
    required this.label,
  }) : super(repaint: position);

  /// 圆筒半径占宽度的比例。
  static const radius = .56;

  final Animation<double> position;
  final List<String> marks;
  final Color accent, ink, label;

  @override
  void paint(Canvas canvas, Size size) {
    const slot = TunerDial.slot;
    const top = 18.0;
    final cx = size.width / 2;
    final r = size.width * radius;
    final pos = position.value;
    final reach = (math.pi / 2) * r / slot;
    final first = ((pos - reach) * 10).floor();
    final lastTick = ((pos + reach) * 10).ceil();
    final paint = Paint()..strokeCap = StrokeCap.round;
    final end = math.max(marks.length - 1, 0) * 10;
    for (var k = first; k <= lastTick; k++) {
      final theta = (k / 10 - pos) * slot / r;
      if (theta.abs() >= math.pi / 2) continue;
      final x = cx + r * math.sin(theta);
      final facing = math.cos(theta);
      final fade = math.pow(facing, 2.2).toDouble();
      final inRange = k >= 0 && k <= end;
      final major = k % 10 == 0 && inRange && marks.isNotEmpty;
      final mid = k % 5 == 0 && !major;
      final length = major ? 24.0 : (mid ? 14.0 : 9.0);
      final alpha =
          (major ? .62 : (mid ? .34 : .2)) * fade * (inRange ? 1 : .4);
      paint
        ..color = ink.withValues(alpha: alpha)
        ..strokeWidth = major ? 1.5 : 1;
      final y = major ? top : top + (24 - length) / 2;
      canvas.drawLine(Offset(x, y), Offset(x, y + length), paint);
      // 刻度下沿一条随圆筒淡出的基线。
      final next = (k + 1) / 10;
      final thetaNext = (next - pos) * slot / r;
      if (thetaNext.abs() < math.pi / 2) {
        canvas.drawLine(
          Offset(x, top + 30),
          Offset(cx + r * math.sin(thetaNext), top + 30),
          Paint()
            ..color = ink.withValues(alpha: .12 * fade)
            ..strokeWidth = 1,
        );
      }
      if (!major) continue;
      final near = (1 - (x - cx).abs() / (slot * .55)).clamp(0.0, 1.0);
      final text = TextPainter(
        text: TextSpan(
          text: marks[k ~/ 10],
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: near > .5 ? FontWeight.w500 : FontWeight.w400,
            color: Color.lerp(
              label,
              ink,
              near,
            )!.withValues(alpha: .2 + .8 * fade),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: slot - 8);
      canvas
        ..save()
        ..translate(x, top + 36)
        ..scale(facing, 1);
      text.paint(canvas, Offset(-text.width / 2, 0));
      canvas.restore();
      text.dispose();
    }
    // 指针：封面色细线，顶上一粒小三角。
    canvas.drawLine(
      Offset(cx, top - 6),
      Offset(cx, top + 30),
      Paint()
        ..color = accent
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cx - 4.5, top - 13)
        ..lineTo(cx + 4.5, top - 13)
        ..lineTo(cx, top - 7)
        ..close(),
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      !listEquals(old.marks, marks) ||
      old.accent != accent ||
      old.ink != ink ||
      old.label != label;
}
