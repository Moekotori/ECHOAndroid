import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/echo_haptics.dart';
import '../../design/single_pointer_guard.dart';
import 'player_controller.dart';
import 'seek_scrub.dart';

/// 按住上一首、下一首快退快进；轻点仍是切歌。
///
/// 按住后每 200 毫秒跳一步：头一秒每步 3 秒（约 15 倍速），之后每步 6 秒。
/// 到曲首或曲尾停下，松手即止。[onSeek] 让歌词等跟着校准。
class HoldScrub extends StatefulWidget {
  const HoldScrub({
    super.key,
    required this.player,
    required this.forward,
    required this.child,
    this.onSeek,
  });

  final PlayerController player;
  final bool forward;
  final Widget child;
  final VoidCallback? onSeek;

  @override
  State<HoldScrub> createState() => _HoldScrubState();
}

class _HoldScrubState extends State<HoldScrub> {
  Timer? _timer;
  final _held = Stopwatch();
  Object? _origin;
  PlayerController? _listening;

  Object get _target => (seekIdentity(widget.player), widget.forward);

  void _begin() {
    _stop();
    _origin = _target;
    _listening = widget.player..addListener(_checkTarget);
  }

  void _checkTarget() {
    if (_origin != _target) _stop();
  }

  @override
  void didUpdateWidget(HoldScrub oldWidget) {
    super.didUpdateWidget(oldWidget);
    _checkTarget();
  }

  void _start() {
    if (_origin != _target || widget.player.duration <= Duration.zero) return;
    EchoHaptics.mediumImpact(context);
    _held
      ..reset()
      ..start();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => _step());
    // 第一步就到曲首或曲尾时，_stop 也必须能取消定时器。
    _step();
  }

  void _step() {
    if (_origin != _target) return _stop();
    final player = widget.player;
    final total = player.duration;
    if (total <= Duration.zero) return _stop();
    // 曲尾留一秒，免得一路快进直接切到下一首。
    final end = total - const Duration(seconds: 1);
    final position = player.position;
    if (widget.forward ? position >= end : position <= Duration.zero) {
      return _stop();
    }
    final jump = Duration(seconds: _held.elapsedMilliseconds < 1000 ? 3 : 6);
    var next = widget.forward ? position + jump : position - jump;
    if (widget.forward && next >= end) next = end;
    if (next <= Duration.zero) next = Duration.zero;
    player.seek(next);
    widget.onSeek?.call();
    if (widget.forward ? next == end : next == Duration.zero) {
      EchoHaptics.selectionClick(context);
      _stop();
    }
  }

  void _stop() {
    _origin = null;
    _listening?.removeListener(_checkTarget);
    _listening = null;
    _timer?.cancel();
    _timer = null;
    _held.stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SinglePointerGuard(
    onBegin: _begin,
    onAbort: _stop,
    onFinish: _stop,
    child: GestureDetector(
      onLongPressStart: (_) => _start(),
      onLongPressEnd: (_) => _stop(),
      onLongPressCancel: _stop,
      child: widget.child,
    ),
  );
}
