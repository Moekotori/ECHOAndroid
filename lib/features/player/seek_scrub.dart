import 'package:flutter/widgets.dart';

import 'player_controller.dart';

/// 进度拖动用来判断「还是不是同一首」的标识：曲目和时长。
Object seekIdentity(PlayerController player) =>
    (player.track?.id, player.duration);

/// 一次进度拖动：按下或横拖开始预览，松手只提交一次。
///
/// 开始时记下 [identity]。拖动途中切歌、时长变化，这次拖动作废、预览清掉，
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
  bool _void = false;
  bool _listening = false;

  /// 预览位置（0–1）；没在拖或已作废时为 null。
  double? get fraction => _fraction;
  bool get active => _fraction != null;

  void start(double fraction) {
    _void = false;
    _fraction = fraction;
    _started = identity();
    _listen(true);
  }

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
    if (_void) return false;
    if (_fraction == null) return true;
    if (identity() == _started) return true;
    _fraction = null;
    _void = true;
    _listen(false);
    onVoid?.call();
    return false;
  }

  void dispose() => _reset();

  void _reset() {
    _fraction = null;
    _started = null;
    _void = false;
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

/// 包在进度条手势外面：系统收走触摸（指针取消）或按下第二根手指时调用 [onAbort]。
///
/// Flutter 的拖动识别器在指针取消时也走「结束」回调，分不出松手和被打断；
/// 这里的监听先于识别器收到事件，先把这次拖动作废，随后的结束回调就不会跳转。
class SeekPointerGuard extends StatefulWidget {
  const SeekPointerGuard({
    super.key,
    required this.onAbort,
    required this.child,
  });

  final VoidCallback onAbort;
  final Widget child;

  @override
  State<SeekPointerGuard> createState() => _SeekPointerGuardState();
}

class _SeekPointerGuardState extends State<SeekPointerGuard> {
  final _down = <int>{};

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) {
      _down.add(e.pointer);
      if (_down.length > 1) widget.onAbort();
    },
    onPointerUp: (e) => _down.remove(e.pointer),
    onPointerCancel: (e) {
      _down.remove(e.pointer);
      widget.onAbort();
    },
    child: widget.child,
  );
}
