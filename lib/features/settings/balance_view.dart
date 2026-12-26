import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import 'equalizer_presets.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';
import 'settings_section.dart';
import '../../l10n/localization.dart';

const _key = 'balance';

/// 声道平衡：从中间往两侧填充的滑轨，靠近中点会吸附回「居中」。
class BalanceView extends StatelessWidget {
  const BalanceView({super.key});

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final v = s.number(_key);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.balance,
                  style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
                ),
              ),
              SettingValueText(formatBalance(v, context.l10n)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _Side('L', strong: v < 0),
              const SizedBox(width: 10),
              const Expanded(child: _BalanceTrack()),
              const SizedBox(width: 10),
              _Side('R', strong: v > 0),
            ],
          ),
          Reveal(
            visible: v != 0,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Center(
                child: Pressable(
                  scale: .94,
                  semanticLabel: context.l10n.restoreCenter,
                  onTap: () => s.set(_key, 0.0),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      context.l10n.restoreCenter,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: c.fg2,
                        decoration: TextDecoration.underline,
                        decorationColor: c.fg3,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side(this.text, {required this.strong});
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      width: 14,
      child: AnimatedDefaultTextStyle(
        duration: Motion.of(context, Motion.fast),
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: strong ? c.fg : c.fg3,
        ),
        child: Text(text, textAlign: TextAlign.center),
      ),
    );
  }
}

class _BalanceTrack extends StatefulWidget {
  const _BalanceTrack();

  @override
  State<_BalanceTrack> createState() => _BalanceTrackState();
}

class _BalanceTrackState extends State<_BalanceTrack> {
  static const _thumb = 12.0;
  static const _snap = .04;
  bool _dragging = false;

  void _set(double dx, double width) {
    final s = SettingsScope.read(context);
    final usable = width - _thumb * 2;
    var v = ((dx - _thumb) / usable * 2 - 1).clamp(-1.0, 1.0);
    if (v.abs() < _snap) v = 0;
    v = (v * 100).round() / 100;
    final old = s.number(_key);
    if (v == old) return;
    if (v == 0 && s.flag('haptics')) EchoHaptics.selectionClick(context);
    s.set(_key, v);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final v = s.number(_key);
    final accent = settingsAccent(context);
    double nudge(double d) => (((v + d) * 100).round() / 100).clamp(-1.0, 1.0);
    return Semantics(
      slider: true,
      label: context.l10n.balance,
      value: formatBalance(v, context.l10n),
      increasedValue: formatBalance(nudge(.05), context.l10n),
      decreasedValue: formatBalance(nudge(-.05), context.l10n),
      onIncrease: () => s.set(_key, nudge(.05)),
      onDecrease: () => s.set(_key, nudge(-.05)),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final usable = w - _thumb * 2;
          final mid = w / 2;
          final tx = _thumb + (v + 1) / 2 * usable;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              setState(() => _dragging = true);
              _set(d.localPosition.dx, w);
            },
            onHorizontalDragUpdate: (d) => _set(d.localPosition.dx, w),
            onHorizontalDragEnd: (_) => setState(() => _dragging = false),
            onHorizontalDragCancel: () => setState(() => _dragging = false),
            onTapUp: (d) => _set(d.localPosition.dx, w),
            child: SizedBox(
              height: 32,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: _thumb,
                    right: _thumb,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.hair,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: mid - 1,
                    child: Container(width: 2, height: 12, color: c.fg3),
                  ),
                  Positioned(
                    left: tx < mid ? tx : mid,
                    width: (tx - mid).abs(),
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: tx - _thumb,
                    child: AnimatedScale(
                      scale: _dragging ? 1.12 : 1,
                      duration: Motion.of(context, Motion.fast),
                      curve: Motion.springOf(context),
                      child: Container(
                        width: _thumb * 2,
                        height: _thumb * 2,
                        decoration: const BoxDecoration(
                          color: Color(0xFFFFFFFF),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
