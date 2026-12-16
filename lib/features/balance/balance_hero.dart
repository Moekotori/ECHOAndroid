import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart' show formatBalance;
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart' show settingsAccent;
import 'balance_levels.dart';
import 'channel_slider.dart';
import 'restore_button.dart';
import '../../design/glass.dart';

const _key = 'balance';

/// 平衡滑轨、左右电平和微调按钮。
class BalanceHero extends StatelessWidget {
  const BalanceHero({super.key});

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final accent = settingsAccent(context);
    final v = s.number(_key);
    final levels = balanceLevelsDb(
      v,
      constantPower: s.flag('channelConstantPower'),
      leftGainDb: s.flag('channelSidesOn') ? s.number('channel.left.gain') : 0,
      rightGainDb: s.flag('channelSidesOn')
          ? s.number('channel.right.gain')
          : 0,
    );
    void set(double next) =>
        s.set(_key, ((next.clamp(-1.0, 1.0)) * 100).round() / 100);

    return GlassCard(
      radius: 20,
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _Level(side: 'L', db: levels.left, dim: v > 0),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      formatBalance(v, l10n),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: v == 0 ? c.fg3 : c.fg2,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                _Level(side: 'R', db: levels.right, dim: v < 0, end: true),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
            child: Row(
              children: [
                _Step(
                  icon: Icons.chevron_left_rounded,
                  label: l10n.balanceStepLeft,
                  onTap: () => set(v - .01),
                ),
                Expanded(
                  child: ChannelSlider(
                    value: v,
                    min: -1,
                    max: 1,
                    step: .01,
                    snap: .04,
                    ticks: 10,
                    height: 44,
                    handle: 22,
                    color: accent,
                    haptics: s.flag('haptics'),
                    label: l10n.balance,
                    valueText: (x) => formatBalance(x, l10n),
                    onChanged: (x) => s.set(_key, x),
                  ),
                ),
                _Step(
                  icon: Icons.chevron_right_rounded,
                  label: l10n.balanceStepRight,
                  onTap: () => set(v + .01),
                ),
              ],
            ),
          ),
          Container(
            height: 1,
            margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            color: c.line,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: RestoreButton(
                label: l10n.restoreCenter,
                visible: v != 0,
                onTap: () => set(0),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一侧的实际电平：小号声道字母，下面是 dB 读数；被衰减的一侧变灰。
class _Level extends StatelessWidget {
  const _Level({
    required this.side,
    required this.db,
    required this.dim,
    this.end = false,
  });
  final String side;
  final double db;
  final bool dim, end;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      width: 96,
      child: Column(
        crossAxisAlignment: end
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Text(
            side,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: c.fg3,
            ),
          ),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: formatDb(db, plus: false)),
                TextSpan(
                  text: ' dB',
                  style: TextStyle(fontSize: 12, color: c.fg3),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 26,
              height: 1.15,
              fontWeight: FontWeight.w300,
              color: dim ? c.fg2 : c.fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .86,
    semanticLabel: label,
    onTap: onTap,
    child: SizedBox(
      width: 36,
      height: 44,
      child: Icon(icon, size: 24, color: EchoColors.of(context).fg2),
    ),
  );
}
