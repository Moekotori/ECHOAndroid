import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 只改变绘制变换，沿用 RenderTransform 的命中测试和语义坐标。
/// [map] 只做数值计算，不能在动画回调里读取继承组件或触发布局。
class MotionTransform extends SingleChildRenderObjectWidget {
  const MotionTransform.slideY({
    super.key,
    required this.progress,
    this.map,
    required super.child,
  }) : _operation = _Operation.slideY;

  const MotionTransform.scale({
    super.key,
    required this.progress,
    this.map,
    required super.child,
  }) : _operation = _Operation.scale;

  const MotionTransform.rotate({
    super.key,
    required this.progress,
    required super.child,
  }) : _operation = _Operation.rotate,
       map = null;

  final ValueListenable<double> progress;
  final double Function(double)? map;
  final _Operation _operation;

  @override
  RenderTransform createRenderObject(BuildContext context) =>
      _RenderMotionTransform()..configure(progress, map, _operation);

  @override
  void updateRenderObject(BuildContext context, RenderTransform renderObject) =>
      (renderObject as _RenderMotionTransform).configure(
        progress,
        map,
        _operation,
      );
}

enum _Operation { slideY, scale, rotate }

class _RenderMotionTransform extends RenderTransform {
  _RenderMotionTransform() : super(transform: Matrix4.identity());

  ValueListenable<double>? _progress;
  double Function(double)? _map;
  _Operation? _operation;
  double? _last;

  void configure(
    ValueListenable<double> progress,
    double Function(double)? map,
    _Operation operation,
  ) {
    if (_progress != progress) {
      if (attached) _progress?.removeListener(_sync);
      _progress = progress;
      if (attached) progress.addListener(_sync);
    }
    _map = map;
    if (operation != _operation) {
      _operation = operation;
      _last = null;
      alignment = operation == _Operation.slideY ? null : Alignment.center;
    }
    _sync();
  }

  void _sync() {
    final t = _progress!.value;
    final value = _map?.call(t) ?? t;
    if (value == _last) return;
    _last = value;
    setIdentity();
    switch (_operation!) {
      case _Operation.slideY:
        translate(0, value);
      case _Operation.scale:
        scale(value, value, 1);
      case _Operation.rotate:
        rotateZ(value);
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress!.addListener(_sync);
    _sync();
  }

  @override
  void detach() {
    _progress!.removeListener(_sync);
    super.detach();
  }
}
