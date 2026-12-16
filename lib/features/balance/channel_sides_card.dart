import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart' show settingsAccent;
import '../settings/settings_section.dart' show Reveal, SettingsCard;
import 'balance_levels.dart';
import 'channel_slider.dart';
import 'restore_button.dart';

const _sides = ['left', 'right'];
const _bands = ['low', 'mid', 'high'];

/// 左右单独调整的默认值，「还原」按这一份写回。
final Map<String, Object> channelSideDefaults = {
  for (final side in _sides) ...{
    'channel.$side.gain': 0.0,
    'channel.$side.invert': false,
    'channel.$side.delay': 0.0,
    for (final band in _bands) 'channel.$side.$band': 0.0,
  },
};

const _labelWidth = 44.0;
const _gap = 20.0;

/// 左右单独：一行开关，打开后展开成表格——左列参数名，右边 L、R 两列。
///
/// 关闭时整块收起，原生层按平直处理（见 `playback_dsp_settings`），数值保留。
class ChannelSidesCard extends StatelessWidget {
  const ChannelSidesCard({super.key});

  static bool changed(SettingsController s) => channelSideDefaults.entries.any(
    (e) => s[e.key] is num ? s.number(e.key) != e.value : s[e.key] != e.value,
  );

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final on = s.flag('channelSidesOn');
    final clipping = _sides.any(
      (side) =>
          s.number('channel.$side.gain') > 0 ||
          _bands.any((b) => s.number('channel.$side.$b') > 0),
    );
    String db(double v) => '${formatDb(v)} dB';

    return SettingsCard(
      children: [
        SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.balancePerChannel,
                    style: TextStyle(fontSize: 15, color: c.fg),
                  ),
                ),
                RestoreButton(
                  visible: on && changed(s),
                  onTap: () => s.setAll(channelSideDefaults),
                ),
                const SizedBox(width: 4),
                EchoSwitch(
                  value: on,
                  onChanged: (v) => s.set('channelSidesOn', v),
                  activeColor: settingsAccent(context),
                ),
              ],
            ),
          ),
        ),
        Reveal(
          visible: on,
          child: Column(
            children: [
              Container(
                height: 1,
                margin: const EdgeInsets.only(left: 16),
                color: c.line,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: _Cells(
                  label: const SizedBox.shrink(),
                  cell: (i) => Text(
                    i == 0 ? 'L' : 'R',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.fg3,
                    ),
                  ),
                ),
              ),
              _SliderRow(
                label: l10n.channelGain,
                name: 'gain',
                min: -12,
                max: 6,
                step: .5,
                ticks: 6,
                format: db,
              ),
              _SliderRow(
                label: l10n.channelDelay,
                name: 'delay',
                min: 0,
                max: 10,
                step: .1,
                ticks: 5,
                format: (v) => '${v.toStringAsFixed(1)} ms',
              ),
              for (final (band, label) in [
                ('low', l10n.channelToneLow),
                ('mid', l10n.channelToneMid),
                ('high', l10n.channelToneHigh),
              ])
                _SliderRow(
                  label: label,
                  name: band,
                  min: -6,
                  max: 3,
                  step: .5,
                  ticks: 6,
                  format: db,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: _Cells(
                  label: _Label(l10n.balanceInvert),
                  cell: (i) => Center(
                    child: EchoSwitch(
                      value: s.flag('channel.${_sides[i]}.invert'),
                      onChanged: (v) => s.set('channel.${_sides[i]}.invert', v),
                      activeColor: settingsAccent(context),
                    ),
                  ),
                ),
              ),
              Reveal(
                visible: clipping,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Text(
                    l10n.balanceClipRisk,
                    style: TextStyle(fontSize: 12, color: warnColor(c)),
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

Color warnColor(EchoColors c) =>
    c.isDark ? const Color(0xFFF29BB0) : const Color(0xFFC23A5E);

/// 一行表格：固定宽的参数名列，后面等宽的 L、R 两格。
class _Cells extends StatelessWidget {
  const _Cells({required this.label, required this.cell});
  final Widget label;
  final Widget Function(int side) cell;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: _labelWidth, child: label),
      Expanded(child: cell(0)),
      const SizedBox(width: _gap),
      Expanded(child: cell(1)),
    ],
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 14, color: EchoColors.of(context).fg),
  );
}

/// 一个参数的左右两条滑轨，读数在滑轨正上方居中；高于 0 dB 的读数标成削波色。
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.name,
    required this.min,
    required this.max,
    required this.step,
    required this.ticks,
    required this.format,
  });

  final String label, name;
  final double min, max, step;
  final int ticks;
  final String Function(double) format;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final accent = settingsAccent(context);
    final haptics = s.flag('haptics');

    Widget cell(int i) {
      final key = 'channel.${_sides[i]}.$name';
      final v = s.number(key);
      return Column(
        children: [
          Text(
            format(v),
            style: TextStyle(
              fontSize: 12,
              color: v > 0 && name != 'delay'
                  ? warnColor(c)
                  : (v == 0 ? c.fg3 : c.fg2),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          ChannelSlider(
            value: v,
            min: min,
            max: max,
            step: step,
            ticks: ticks,
            height: 34,
            handle: 18,
            color: accent,
            haptics: haptics,
            label: '${i == 0 ? 'L' : 'R'} $label',
            valueText: format,
            onChanged: (x) => s.set(key, x),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            width: _labelWidth,
            height: 34,
            child: Align(alignment: Alignment.centerLeft, child: _Label(label)),
          ),
          Expanded(child: cell(0)),
          const SizedBox(width: _gap),
          Expanded(child: cell(1)),
        ],
      ),
    );
  }
}
