import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/single_pointer_guard.dart';
import '../../design/toast.dart';
import 'connected_device.dart';
import 'hub/hub_widgets.dart';
import '../../l10n/localization.dart';

/// 浏览 PC 曲库时放在来源切换条右侧的紧凑开关：左为本机播放，右为遥控电脑。
///
/// 和互联页设备卡片的「遥控模式」是同一个状态，见 [RemoteController.setRemoteMode]。
/// 手感与 EchoSwitch 一致：弹簧移动、按住拉长、可直接拖动；旋钮里的图标随位置变形。
class RemoteModeToggle extends StatefulWidget {
  const RemoteModeToggle({super.key});

  static const width = 46.0, height = 28.0;

  /// 有可遥控的电脑会话时才显示。
  static bool available(BuildContext context) {
    final device = ConnectedDevice.of(context);
    return device.name != null &&
        device.controller?.canUseRemoteMode == true &&
        device.controller?.pcOutputOnly == false;
  }

  @override
  State<RemoteModeToggle> createState() => _RemoteModeToggleState();
}

class _RemoteModeToggleState extends State<RemoteModeToggle>
    with TickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 30,
  );
  static const _inset = 2.0;
  static const _knob = RemoteModeToggle.height - _inset * 2;
  static const _stretch = 5.0;
  static const _travel = RemoteModeToggle.width - _inset * 2 - _knob;

  late final _pos = AnimationController.unbounded(vsync: this);
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 260),
  );
  bool _dragging = false;
  bool? _on;
  Object? _pressed;

  Object? _target(ConnectedDevice device) {
    final remote = device.controller;
    if (device.name == null ||
        remote == null ||
        remote.pcOutputOnly ||
        !remote.canUseRemoteMode ||
        device.remoteMode != remote.remoteMode) {
      return null;
    }
    return (remote.sessionKey, remote.remoteMode);
  }

  void _abort() {
    _pressed = null;
    _dragging = false;
    _press.reverse();
    _settle(ConnectedDevice.of(context).remoteMode ? 1 : 0);
  }

  void _finish(bool value, [double velocity = 0]) {
    if (_pressed == null || _pressed != _target(ConnectedDevice.of(context))) {
      return _abort();
    }
    _pressed = null;
    _commit(value, velocity);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final device = ConnectedDevice.of(context);
    final on = device.remoteMode;
    if (_pressed != null && _pressed != _target(device)) _abort();
    if (_on == null) {
      _pos.value = on ? 1 : 0;
    } else if (on != _on && !_dragging) {
      // 别处（互联页卡片、断开连接）改了状态，也用弹簧过去。
      _settle(on ? 1 : 0);
    }
    _on = on;
  }

  void _settle(double target, [double velocity = 0]) {
    if (Motion.reduced(context)) {
      _pos.value = target;
      return;
    }
    _pos.animateWith(SpringSimulation(_spring, _pos.value, target, velocity));
  }

  void _commit(bool on, [double velocity = 0]) {
    final device = ConnectedDevice.of(context);
    if (_target(device) == null) return _abort();
    // 旋钮先动起来，再切换状态和弹提示，松手那一帧就有反馈。
    _settle(on ? 1 : 0, velocity);
    if (on == device.remoteMode) return;
    EchoHaptics.selectionClick(context);
    _on = on;
    device.controller?.setRemoteMode(on);
    final pc = device.name ?? context.l10n.computer;
    if (on) {
      showEchoToast(
        context,
        context.l10n.controllingDevice(pc),
        icon: Icons.desktop_windows_rounded,
        detail: context.l10n.remoteModeActionDetail,
        accent: hubOnline,
      );
    } else {
      showEchoToast(
        context,
        context.l10n.playOnPhone,
        icon: Icons.smartphone_rounded,
        detail: context.l10n.phoneModeDetail(pc),
        accent: const Color(0xFF5E5CE6),
      );
    }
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
    final device = ConnectedDevice.of(context);
    final on = device.remoteMode;
    final off = c.isDark ? const Color(0x29FFFFFF) : const Color(0xFFE2E2E8);
    return Semantics(
      button: true,
      toggled: on,
      label: context.l10n.remoteForDevice(device.name ?? context.l10n.computer),
      value: on ? context.l10n.pcSongsOnPc : context.l10n.pcSongsOnPhone,
      onTap: () => _commit(!on),
      child: SinglePointerGuard(
        onBegin: () => _pressed = _target(device),
        onAbort: _abort,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _press.forward(),
          onTapCancel: () => _press.reverse(),
          onTapUp: (_) => _press.reverse(),
          onTap: () => _finish(!on),
          onHorizontalDragStart: (_) {
            if (_pressed == null) return;
            _dragging = true;
            _press.forward();
            _pos.stop();
          },
          onHorizontalDragUpdate: (d) {
            if (!_dragging) return;
            _pos.value = (_pos.value + d.delta.dx / _travel).clamp(-.06, 1.06);
          },
          onHorizontalDragEnd: (d) {
            if (!_dragging) return;
            _dragging = false;
            _press.reverse();
            final v = d.velocity.pixelsPerSecond.dx / _travel;
            _finish(v.abs() > 2 ? v > 0 : _pos.value > .5, v);
          },
          onHorizontalDragCancel: () {
            if (_dragging) _abort();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 76),
                    child: Text(
                      on
                          ? context.l10n.pcSongsOnPc
                          : context.l10n.pcSongsOnPhone,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                        color: on ? c.fg : c.fg2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_pos, _press]),
                    builder: (context, _) {
                      final t = _pos.value;
                      final k = t.clamp(0.0, 1.0);
                      final stretch =
                          _stretch * Curves.easeOut.transform(_press.value);
                      return SizedBox(
                        width: RemoteModeToggle.width,
                        height: RemoteModeToggle.height,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Color.lerp(off, hubOnline, k),
                                  borderRadius: BorderRadius.circular(
                                    RemoteModeToggle.height / 2,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: _inset + (_travel - stretch) * t,
                              top: _inset,
                              width: _knob + stretch,
                              height: _knob,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFFFFF),
                                  borderRadius: BorderRadius.circular(
                                    _knob / 2,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x40000000),
                                      blurRadius: 3,
                                      offset: Offset(0, .5),
                                    ),
                                  ],
                                ),
                                child: _KnobIcon(k: k),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 手机图标随旋钮右移旋出、淡出，电脑图标从另一侧旋入，颜色跟着轨道过渡。
class _KnobIcon extends StatelessWidget {
  const _KnobIcon({required this.k});
  final double k;

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(const Color(0xFF6E6E78), hubOnline, k)!;
    Widget icon(IconData data, double visible, double turn) {
      final v = visible.clamp(0.0, 1.0);
      return Opacity(
        opacity: Curves.easeIn.transform(v),
        child: Transform.rotate(
          angle: turn,
          child: Transform.scale(
            scale: .6 + .4 * v,
            child: Icon(data, size: 14, color: color),
          ),
        ),
      );
    }

    return Stack(
      alignment: Alignment.center,
      children: [
        icon(Icons.smartphone_rounded, 1 - k * 1.6, k * .9),
        icon(Icons.desktop_windows_rounded, k * 1.6 - .6, (k - 1) * .9),
      ],
    );
  }
}
