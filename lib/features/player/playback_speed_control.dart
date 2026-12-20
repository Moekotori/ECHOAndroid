import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import '../balance/channel_slider.dart';
import 'player_controller.dart';

/// 播放速度：先是一个开关，打开后才展开倍速滑块和「保持原音高」。
/// 关掉即恢复 1.00×。拖动只改本地显示，松手才下发给播放服务。
class PlaybackSpeedControl extends StatefulWidget {
  const PlaybackSpeedControl({super.key, this.rowHeight = 50});

  /// 开关那一行的高度，跟随所在列表的行高。
  final double rowHeight;

  @override
  State<PlaybackSpeedControl> createState() => _PlaybackSpeedControlState();
}

class _PlaybackSpeedControlState extends State<PlaybackSpeedControl> {
  double? _drag;
  int? _pointer;

  /// 打开开关但还没拖动时速度仍是 1.00×，靠它保持展开。
  bool _opened = false;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final player = PlayerScope.of(context);
    final l10n = context.l10n;
    final locked = player.nativeState.speedLocked;
    final value = locked ? 1.0 : (_drag ?? player.speed).clamp(0.5, 2.0);
    final on = !locked && (_opened || value != 1 || player.nightcore);
    void setRate(double rate) =>
        player.setPlaybackSpeed(rate, nightcore: player.nightcore);
    // 等这次触摸的手势全部结算完（轻点会在抬手时才定位）再下发。
    void commit(int pointer) => scheduleMicrotask(() {
      if (!mounted || _pointer != pointer) return;
      _pointer = null;
      final rate = _drag;
      if (rate == null) return;
      setState(() => _drag = null);
      if (rate != player.speed) setRate(rate);
    });
    void cancel() {
      _pointer = null;
      if (_drag != null) setState(() => _drag = null);
    }

    void toggle(bool v) {
      cancel();
      setState(() => _opened = v);
      if (!v && (player.speed != 1 || player.nightcore)) {
        player.setPlaybackSpeed(1, nightcore: false);
      }
    }

    final label = TextStyle(fontSize: 15, color: c.fg);
    final bound = TextStyle(
      fontSize: 12,
      color: c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Opacity(
          opacity: locked ? .4 : 1,
          child: SizedBox(
            height: widget.rowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.linkPlaybackRate, style: label)),
                  if (on)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        '${value.toStringAsFixed(2)}×',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: value == 1 ? c.fg2 : c.fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  EchoSwitch(
                    value: on,
                    activeColor: c.fg,
                    compact: true,
                    onChanged: locked ? null : toggle,
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: !on
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 两端标出范围；当前倍速已在上面一行。
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        children: [
                          Text('0.5×', style: bound),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Listener(
                              onPointerDown: (event) =>
                                  _pointer = event.pointer,
                              onPointerUp: (event) => commit(event.pointer),
                              onPointerCancel: (_) => cancel(),
                              child: ChannelSlider(
                                value: value,
                                min: .5,
                                max: 2,
                                step: .05,
                                origin: 1,
                                snap: .03,
                                ticks: 6,
                                height: 28,
                                label: l10n.linkPlaybackRate,
                                valueText: (v) => '${v.toStringAsFixed(2)}×',
                                onChanged: (v) {
                                  // 读屏的增减动作没有触摸抬起事件，直接下发。
                                  if (_pointer == null) {
                                    setRate(v);
                                  } else {
                                    setState(() => _drag = v);
                                  }
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text('2×', style: bound),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 36,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                l10n.keepPitch,
                                style: TextStyle(fontSize: 13, color: c.fg2),
                              ),
                            ),
                            EchoSwitch(
                              value: !player.nightcore,
                              activeColor: c.fg,
                              compact: true,
                              onChanged: (v) =>
                                  player.setPlaybackSpeed(value, nightcore: !v),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
