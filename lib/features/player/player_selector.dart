import 'package:flutter/widgets.dart';

import 'player_controller.dart';

/// 只在本控件使用的播放状态发生变化时重建，隐藏的标签暂停监听。
class PlayerSelector<T> extends StatefulWidget {
  const PlayerSelector({
    super.key,
    required this.player,
    required this.select,
    required this.builder,
  });

  final PlayerController player;
  final T Function(PlayerController) select;
  final Widget Function(BuildContext, T) builder;

  @override
  State<PlayerSelector<T>> createState() => _PlayerSelectorState<T>();
}

class _PlayerSelectorState<T> extends State<PlayerSelector<T>> {
  PlayerController? _listening;
  late T _value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listen(TickerMode.valuesOf(context).enabled ? widget.player : null);
  }

  @override
  void didUpdateWidget(PlayerSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_listening != null) _listen(widget.player);
  }

  void _listen(PlayerController? player) {
    if (identical(_listening, player)) return;
    _listening?.removeListener(_changed);
    _listening = player;
    player?.addListener(_changed);
  }

  void _changed() {
    final next = widget.select(widget.player);
    if (_value != next) setState(() => _value = next);
  }

  @override
  Widget build(BuildContext context) {
    _value = widget.select(widget.player);
    return widget.builder(context, _value);
  }

  @override
  void dispose() {
    _listen(null);
    super.dispose();
  }
}
