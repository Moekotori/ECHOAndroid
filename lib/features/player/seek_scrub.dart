import 'package:flutter/widgets.dart';

import '../../design/single_pointer_guard.dart';
import 'player_controller.dart';

/// 队列中的两条记录可能是同一首歌。定位时同时核对播放会话、曲目、队列位置和时长。
Object seekIdentity(PlayerController player) => (
  player,
  player.track?.id,
  player.nativeState.queueIndex ?? player.sampleQueueIndex,
  player.duration,
);

/// 一次进度拖动：按下或横拖开始预览，松手只提交一次。
///
/// 在原始按下事件 [press] 记下 [identity]，不等手势识别。切歌、时长变化时清掉预览，
/// 直到手指抬起都不再恢复，也不会把比例提交到新歌上。手势被打断时用 [cancel]，
/// 同样不跳转。
class SeekScrub {
  SeekScrub({required this.identity, this.changes, this.onVoid});

  /// 当前曲目与时长；开始拖动、每次移动、松手和 [changes] 通知时读取。
  final Object? Function() identity;

  /// 播放状态的变化通知；拖动期间才监听，给了才会在手指不动时也及时作废。
  final Listenable? changes;

  /// 预览因作废被清掉时调用，用来刷新界面。
  final VoidCallback? onVoid;

  double? _fraction;
  Object? _started;
  bool _pressed = false;
  bool _listening = false;

  /// 预览位置（0–1）；没在拖或已作废时为 null。
  double? get fraction => _fraction;
  bool get active => _fraction != null;

  void press() {
    _pressed = true;
    _started = identity();
    _listen(true);
  }

  void start(double fraction) {
    if (check()) _fraction = fraction;
  }

  /// 点按让位给横拖时只收起预览，保留按下时的目标。识别器不能重启已作废的触摸。
  void cancelPreview() {
    if (!active) return;
    _fraction = null;
    onVoid?.call();
  }

  /// 原始抬起事件先于识别器的松手回调。停止监听，但仍允许当次回调核对目标。
  void release() => _listen(false);

  /// 更新预览。返回 false 表示这次拖动没开始或已作废，预览没变。
  bool move(double fraction) {
    if (_fraction == null || !check()) return false;
    _fraction = fraction;
    return true;
  }

  /// 松手：返回要跳转的比例；没开始或已作废时返回 null。
  double? end() {
    final fraction = check() ? _fraction : null;
    _reset();
    return fraction;
  }

  /// 手势被打断：清掉预览，不跳转。返回之前是否有预览。
  bool cancel() {
    final had = _fraction != null;
    _reset();
    return had;
  }

  /// 曲目或时长和开始时不同就作废。返回这次拖动是否仍然有效。
  bool check() {
    if (!_pressed) return false;
    if (identity() == _started) return true;
    if (cancel()) onVoid?.call();
    return false;
  }

  void dispose() => _reset();

  void _reset() {
    _fraction = null;
    _started = null;
    _pressed = false;
    _listen(false);
  }

  void _listen(bool on) {
    final source = changes;
    if (source == null || on == _listening) return;
    _listening = on;
    if (on) {
      source.addListener(_changed);
    } else {
      source.removeListener(_changed);
    }
  }

  void _changed() => check();
}

/// 特殊播放页共用点按与拖动的提交规则，保留各自的进度绘制和时间提示。
mixin SeekBarGestures<T extends StatefulWidget> on State<T> {
  Object get seekTarget;

  late final _preview = SeekScrub(identity: () => seekTarget);
  double? get seekPreview => _preview.fraction;

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    _preview.check();
  }

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  void _cancelSeek() {
    if (_preview.cancel()) setState(() {});
  }

  Widget seekBar({
    required bool enabled,
    required ValueChanged<double> onSeek,
    required Widget child,
    VoidCallback? onDragStart,
  }) => LayoutBuilder(
    builder: (context, box) {
      if (!enabled || box.maxWidth <= 0) return child;
      double at(Offset p) => (p.dx / box.maxWidth).clamp(0.0, 1.0);
      return SinglePointerGuard(
        onBegin: _preview.press,
        onAbort: _cancelSeek,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (_preview.check()) onSeek(at(d.localPosition));
          },
          onHorizontalDragStart: (d) {
            if (!_preview.check()) return;
            onDragStart?.call();
            setState(() => _preview.start(at(d.localPosition)));
          },
          onHorizontalDragUpdate: (d) {
            if (_preview.move(at(d.localPosition))) setState(() {});
          },
          onHorizontalDragEnd: (_) {
            final active = _preview.active;
            final target = _preview.end();
            if (active) setState(() {});
            if (target != null) onSeek(target);
          },
          onHorizontalDragCancel: () {
            if (_preview.active) _cancelSeek();
          },
          child: child,
        ),
      );
    },
  );
}
