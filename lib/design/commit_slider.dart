import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'single_pointer_guard.dart';

/// 松手才下发命令的滑块。保留 Material 原有的读屏、键盘和点按操作。
///
/// Slider 在手势被取消或被外层滚动接管时也会调用 onChangeEnd。
/// 目标改变时页面负责重置预览，这里同时拦住旧手势后续的移动与结束。
class CommitSlider extends StatefulWidget {
  const CommitSlider({
    super.key,
    required this.target,
    required this.value,
    required this.onPreview,
    required this.onCancel,
    required this.onCommit,
    this.onStart,
    this.min = 0,
    this.max = 1,
    this.activeColor,
    this.semanticFormatterCallback,
  });

  final Object target;
  final double value, min, max;
  final Color? activeColor;
  final String Function(double)? semanticFormatterCallback;
  final ValueChanged<double>? onStart;
  final ValueChanged<double> onPreview;
  final VoidCallback onCancel;
  final ValueChanged<double>? onCommit;

  @override
  State<CommitSlider> createState() => _CommitSliderState();
}

class _CommitSliderState extends State<CommitSlider> {
  bool _touching = false;
  bool _blocked = false;
  bool _active = false;

  @override
  void didUpdateWidget(CommitSlider old) {
    super.didUpdateWidget(old);
    if (old.target != widget.target ||
        old.min != widget.min ||
        old.max != widget.max ||
        (old.onCommit == null) != (widget.onCommit == null)) {
      _blocked = _touching;
      _active = false;
    }
  }

  void _abort() {
    _blocked = true;
    if (!_active) return;
    _active = false;
    widget.onCancel();
  }

  void _finish() {
    _touching = false;
    // 先让识别器结算本次触摸。读屏和键盘没有下一次按下事件。
    if (_blocked) {
      scheduleMicrotask(() {
        if (!_touching) _blocked = false;
      });
    }
  }

  void _end(double value) {
    if (!_active) return;
    if (_touching) return _abort();
    _active = false;
    widget.onCommit?.call(value);
  }

  @override
  Widget build(BuildContext context) => SinglePointerGuard(
    onBegin: () {
      _blocked = false;
      _touching = true;
    },
    onAbort: _abort,
    onFinish: _finish,
    child: Slider(
      value: widget.value,
      min: widget.min,
      max: widget.max,
      activeColor: widget.activeColor,
      semanticFormatterCallback: widget.semanticFormatterCallback,
      onChangeStart: (v) {
        if (_blocked || widget.onCommit == null) return;
        _active = true;
        widget.onStart?.call(v);
      },
      onChanged: widget.onCommit == null
          ? null
          : (v) {
              if (_active) widget.onPreview(v);
            },
      onChangeEnd: _end,
    ),
  );
}
