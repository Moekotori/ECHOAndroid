import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'echo_wordmark.dart';
import 'motion.dart';

/// 可以按的 ECHO 字标。
///
/// 手指按住哪个字母，哪个字母就沉下去；横着滑过时四个字母像琴键一样依次起落。
/// 离开一个字母时它弹回原位并留下一圈散开的回声，抬手时声波再往外送一道。
class TouchableWordmark extends StatefulWidget {
  const TouchableWordmark({
    super.key,
    required this.color,
    this.waveColor,
    this.height = 22,
    this.reveal,
    this.trace,
    this.pulse,
    this.padding = EdgeInsets.zero,
    this.enabled = true,
    this.haptics = true,
  });

  final Color color;
  final Color? waveColor;
  final double height;
  final Animation<double>? reveal, trace, pulse;

  /// 字标四周一并响应触摸的留白。
  final EdgeInsets padding;

  /// 入场动画还在描字母时关掉，画完再响应。
  final bool enabled;

  /// 换到另一个字母时是否给一下触感。
  final bool haptics;

  @override
  State<TouchableWordmark> createState() => _TouchableWordmarkState();
}

class _TouchableWordmarkState extends State<TouchableWordmark>
    with SingleTickerProviderStateMixin {
  // 弹簧的刚度与阻尼。阻尼比约 0.53，松手时越过原位一点再停下。
  static const _stiffness = 520.0, _damping = 24.0;
  static const _echoSeconds = .72, _rippleSeconds = .9;
  static const _maxEchoes = 6;

  final _touch = WordmarkTouch();
  final _velocity = List<double>.filled(4, 0);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  int? _pointer, _held;
  // 系统关掉动画时只留按下的形态；设置为「减弱」时不回弹。
  bool _still = false, _calm = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    _calm = MotionPreference.calmOf(context);
  }

  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    // 掉帧后不一步跨太远，免得弹簧甩出去。
    final dt = math.min((elapsed - _last).inMicroseconds / 1e6, 1 / 30);
    _last = elapsed;
    final damping = _calm ? 2 * math.sqrt(_stiffness) : _damping;
    var moving = false;
    for (var i = 0; i < 4; i++) {
      final target = i == _held ? 1.0 : 0.0;
      final x = _touch.press[i];
      final v =
          _velocity[i] +
          (_stiffness * (target - x) - damping * _velocity[i]) * dt;
      final next = x + v * dt;
      if ((target - next).abs() < .002 && v.abs() < .02) {
        _touch.press[i] = target;
        _velocity[i] = 0;
      } else {
        _touch.press[i] = next;
        _velocity[i] = v;
        moving = true;
      }
    }
    for (var i = _touch.echoes.length - 1; i >= 0; i--) {
      final (letter, t) = _touch.echoes[i];
      final next = t + dt / _echoSeconds;
      next < 1 ? _touch.echoes[i] = (letter, next) : _touch.echoes.removeAt(i);
    }
    _touch.ripple = math.min(1, _touch.ripple + dt / _rippleSeconds);
    _touch.changed();
    if (!moving && _touch.echoes.isEmpty && _touch.ripple == 1) _ticker.stop();
  }

  void _echo(int letter) {
    if (_touch.echoes.length == _maxEchoes) _touch.echoes.removeAt(0);
    _touch.echoes.add((letter, 0));
  }

  /// 手指落到第 [letter] 个字母上；从别的字母滑过来时，前一个弹回并留下回声。
  void _hold(int letter) {
    final before = _held;
    if (before == letter) return;
    _held = letter;
    if (widget.haptics) HapticFeedback.selectionClick();
    if (_still) {
      _touch.press
        ..fillRange(0, 4, 0)
        ..[letter] = 1;
      _touch.changed();
      return;
    }
    if (before != null) _echo(before);
    _wake();
  }

  /// 手指离开。[echo] 为假时只让字母回到原位，用于触摸被取消。
  void _release({required bool echo}) {
    final letter = _held;
    _pointer = null;
    _held = null;
    if (letter == null) return;
    if (_still) {
      _touch.press.fillRange(0, 4, 0);
      _touch.changed();
      return;
    }
    if (echo) {
      _echo(letter);
      _touch.ripple = 0;
    }
    _wake();
  }

  int _letterAt(Offset local) =>
      EchoWordmark.letterAt(widget.height, local.dx - widget.padding.left);

  @override
  void didUpdateWidget(TouchableWordmark old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _release(echo: false);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _touch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (e) {
      if (!widget.enabled || _pointer != null) return;
      _pointer = e.pointer;
      _hold(_letterAt(e.localPosition));
    },
    onPointerMove: (e) {
      if (e.pointer == _pointer) _hold(_letterAt(e.localPosition));
    },
    onPointerUp: (e) {
      if (e.pointer == _pointer) _release(echo: true);
    },
    onPointerCancel: (e) {
      if (e.pointer == _pointer) _release(echo: false);
    },
    child: Padding(
      padding: widget.padding,
      child: EchoWordmark(
        color: widget.color,
        waveColor: widget.waveColor,
        height: widget.height,
        reveal: widget.reveal,
        trace: widget.trace,
        pulse: widget.pulse,
        touch: _touch,
      ),
    ),
  );
}
