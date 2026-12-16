import 'package:echo_platform/echo_platform.dart'
    show ChannelTestTone, PlaybackChannelMode;
import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import '../settings/settings_catalog.dart' show SettingNotice;
import '../settings/settings_controller.dart';
import '../settings/local_audio_capabilities.dart';
import '../settings/settings_rows.dart' show SettingNoticeStrip, settingsAccent;
import '../settings/settings_section.dart' show Reveal, SettingsCard;
import 'balance_hero.dart';
import 'balance_test_sheet.dart';
import 'channel_sides_card.dart';
import '../../design/page_surface.dart';

/// 声道平衡页：顶栏开关，平衡主卡，输出与对调，可开关的左右单独调整。
///
/// 全部值存在设置里，经 `playback_dsp_settings` 下发；本页不持有状态。
class BalancePage extends StatelessWidget {
  const BalancePage({super.key});

  static bool _effectsOff(SettingsController s) => localDspBypassed(s);

  static String _modeLabel(AppLocalizations l10n, String mode) =>
      switch (mode) {
        'sum' => l10n.channelMonoSum,
        'left' => l10n.channelLeftOnly,
        'right' => l10n.channelRightOnly,
        _ => l10n.channelStereo,
      };

  Future<void> _pickMode(BuildContext context, SettingsController s) async {
    final l10n = context.l10n;
    final picked = await showChoiceSheet(
      context,
      title: l10n.balanceOutput,
      options: [for (final m in PlaybackChannelMode.values) (m.name, null)],
      selected: s.text('channelMode'),
      optionLabel: (m) => _modeLabel(l10n, m),
    );
    if (picked != null) s.set('channelMode', picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final pad = MediaQuery.paddingOf(context);
    final on = s.flag('channelRoutingOn');
    final bypassed = _effectsOff(s);

    return PageSurface(
      child: Column(
        children: [
          SizedBox(height: pad.top),
          _Header(
            title: l10n.balance,
            value: on,
            onChanged: (v) => s.set('channelRoutingOn', v),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: pad.bottom + 32),
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              children: [
                Reveal(
                  visible: bypassed,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SettingNoticeStrip(
                        notice: SettingNotice(
                          when: _effectsOff,
                          text: l10n.effectsBypassedNotice,
                          action: l10n.disableBitPerfect,
                          key: 'bitPerfect',
                          value: false,
                        ),
                      ),
                    ),
                  ),
                ),
                if (ChannelTestTone.available)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: SettingsCard(
                      children: [
                        _Row(
                          label: l10n.channelTest,
                          onTap: () => openBalanceTest(context),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: c.fg2,
                          ),
                        ),
                      ],
                    ),
                  ),
                AnimatedOpacity(
                  opacity: on ? 1 : .38,
                  duration: Motion.of(context, Motion.medium),
                  curve: Motion.emphasized,
                  child: IgnorePointer(
                    ignoring: !on,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, w) in <Widget>[
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: BalanceHero(),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                            child: SettingsCard(
                              children: [
                                _Row(
                                  label: l10n.balanceOutput,
                                  onTap: () => _pickMode(context, s),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _modeLabel(l10n, s.text('channelMode')),
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: c.fg2,
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 20,
                                        color: c.fg3,
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  height: 1,
                                  margin: const EdgeInsets.only(left: 16),
                                  color: c.line,
                                ),
                                _Row(
                                  label: l10n.balanceSwap,
                                  trailing: EchoSwitch(
                                    value: s.flag('channelSwap'),
                                    onChanged: (v) => s.set('channelSwap', v),
                                    activeColor: settingsAccent(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                            child: ChannelSidesCard(),
                          ),
                        ].indexed)
                          StaggerIn(order: i, child: w),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.trailing, this.onTap});
  final String label;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final row = SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: TextStyle(fontSize: 15, color: c.fg)),
            ),
            trailing,
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: row,
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Pressable(
            scale: .86,
            onTap: () => Navigator.of(context).maybePop(),
            semanticLabel: context.l10n.back,
            child: SizedBox(
              width: 52,
              height: 48,
              child: Icon(Icons.chevron_left_rounded, size: 28, color: c.fg),
            ),
          ),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
          ),
          Semantics(
            label: title,
            toggled: value,
            child: EchoSwitch(
              value: value,
              onChanged: onChanged,
              activeColor: settingsAccent(context),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}
