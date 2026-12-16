import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'player_controller.dart';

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

  void _start() {
    if (widget.player.duration <= Duration.zero) return;
    HapticFeedback.mediumImpact();
    _held
      ..reset()
      ..start();
    _step();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => _step());
  }

  void _step() {
    final player = widget.player;
    final total = player.duration;
    if (total <= Duration.zero) return _stop();
    final jump = Duration(seconds: _held.elapsedMilliseconds < 1000 ? 3 : 6);
    var next = widget.forward ? player.position + jump : player.position - jump;
    // 曲尾留一秒，免得一路快进直接切到下一首。
    final end = total - const Duration(seconds: 1);
    if (next >= end) next = end;
    if (next <= Duration.zero) next = Duration.zero;
    player.seek(next);
    widget.onSeek?.call();
    if (next == end || next == Duration.zero) {
      HapticFeedback.selectionClick();
      _stop();
    }
  }

  void _stop() {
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
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: (_) => _start(),
    onLongPressEnd: (_) => _stop(),
    onLongPressCancel: _stop,
    child: widget.child,
  );
}
