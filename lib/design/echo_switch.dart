import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'echo_haptics.dart';
import 'motion.dart';
import 'single_pointer_guard.dart';

/// 开关。旋钮用弹簧移动，按住时横向拉长，也可以直接拖动；轨道颜色跟着旋钮位置渐变。
class EchoSwitch extends StatefulWidget {
  const EchoSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.activeColor,
    this.compact = false,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;

  /// 小号开关，用于抽屉里的紧凑行。
  final bool compact;

  static const width = 51.0, height = 31.0;
  static const compactWidth = 38.0, compactHeight = 23.0;

  Size get size => compact
      ? const Size(compactWidth, compactHeight)
      : const Size(width, height);

  @override
  State<EchoSwitch> createState() => _EchoSwitchState();
}

class _EchoSwitchState extends State<EchoSwitch> with TickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 30,
  );
  late final _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.value ? 1 : 0,
  );
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 260),
  );
  bool _dragging = false;
  bool _cancelled = false;

  void _abort() {
    _cancelled = true;
    _dragging = false;
    _press.reverse();
    _settle(widget.value ? 1 : 0);
  }

  void _settle(double target, [double velocity = 0]) {
    if (Motion.reduced(context)) {
      _pos.value = target;
      return;
    }
    _pos.animateWith(SpringSimulation(_spring, _pos.value, target, velocity));
  }

  @override
  void didUpdateWidget(EchoSwitch old) {
    super.didUpdateWidget(old);
    if (_dragging && (widget.onChanged == null || old.value != widget.value)) {
      _abort();
    } else if (!_dragging && old.value != widget.value) {
      _settle(widget.value ? 1 : 0);
    }
  }

  void _emit(bool v) {
    if (_cancelled || widget.onChanged == null) return;
    if (v == widget.value) {
      _settle(v ? 1 : 0);
      return;
    }
    EchoHaptics.selectionClick(context);
    widget.onChanged?.call(v);
  }

  @override
  void dispose() {
    _pos.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final enabled = widget.onChanged != null;
    final size = widget.size;
    // 旋钮直径为高度减去上下各 2 的内边距。
    final travel = size.width - 4 - (size.height - 4);
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: SinglePointerGuard(
        onBegin: () => _cancelled = false,
        onAbort: _abort,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => _press.forward() : null,
          onTapCancel: () => _press.reverse(),
          onTapUp: (_) => _press.reverse(),
          onTap: enabled ? () => _emit(!widget.value) : null,
          onHorizontalDragStart: enabled
              ? (_) {
                  if (_cancelled) return;
                  _dragging = true;
                  _press.forward();
                  _pos.stop();
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (d) {
                  if (!_dragging) return;
                  _pos.value = (_pos.value + d.delta.dx / travel).clamp(
                    -.05,
                    1.05,
                  );
                }
              : null,
          onHorizontalDragEnd: enabled
              ? (d) {
                  if (!_dragging) return;
                  _dragging = false;
                  _press.reverse();
                  final v = d.velocity.pixelsPerSecond.dx / travel;
                  final on = v.abs() > 2 ? v > 0 : _pos.value > .5;
                  _settle(on ? 1 : 0, v);
                  _emit(on);
                }
              : null,
          onHorizontalDragCancel: () {
            if (_dragging) _abort();
          },
          child: RepaintBoundary(
            child: CustomPaint(
              size: size,
              painter: _SwitchPainter(
                pos: _pos,
                press: _press,
                off: c.isDark
                    ? const Color(0x29FFFFFF)
                    : const Color(0xFFE2E2E8),
                on: widget.activeColor,
                knobOn: widget.activeColor.computeLuminance() > .6
                    ? c.bg
                    : const Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({
    required this.pos,
    required this.press,
    required this.off,
    required this.on,
    required this.knobOn,
  }) : super(repaint: Listenable.merge([pos, press]));

  final Animation<double> pos, press;
  final Color off, on, knobOn;

  @override
  void paint(Canvas canvas, Size size) {
    final t = pos.value;
    final k = t.clamp(0.0, 1.0);
    final track = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas.drawRRect(track, Paint()..color = Color.lerp(off, on, k)!);

    const inset = 2.0;
    final d = size.height - inset * 2;
    final stretch = size.height * .16 * Curves.easeOut.transform(press.value);
    final w = d + stretch;
    final travel = size.width - inset * 2 - w;
    final x = inset + travel * t;
    final knob = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, inset, w, d),
      Radius.circular(d / 2),
    );
    final path = Path()..addRRect(knob);
    canvas.drawShadow(
      path.shift(const Offset(0, .5)),
      const Color(0x66000000),
      2.5,
      false,
    );
    canvas.drawRRect(
      knob,
      Paint()
        ..color = Color.lerp(const Color(0xFFFFFFFF), knobOn, math.max(0, k))!,
    );
  }

  @override
  bool shouldRepaint(_SwitchPainter old) =>
      old.on != on || old.off != off || old.knobOn != knobOn;
}
