import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/text_sheet.dart';
import '../../l10n/localization.dart';
import 'plugin_controller.dart';
import 'plugin_manifest.dart';
import 'plugin_slider.dart';
import 'plugin_widgets.dart';

/// The same parameter controls are used in plugin pages and the manager.
class PluginParameter extends StatelessWidget {
  const PluginParameter({super.key, required this.plugin, required this.field});
  final InstalledPlugin plugin;
  final PluginSetting field;

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final value = controller.values(plugin)[field.key]!;
    void change(Object value) =>
        controller.setValue(plugin.id, field.key, value);
    return switch (field.type) {
      'toggle' => PluginSwitchRow(
        label: field.label,
        value: value as bool,
        onChanged: change,
      ),
      'slider' => PluginSlider(
        label: field.label,
        value: (value as num).toDouble(),
        min: field.min,
        max: field.max,
        onChanged: change,
      ),
      'choice' => PluginRow(
        label: field.label,
        value: value as String,
        chevron: true,
        onTap: () async {
          final picked = await showChoiceSheet(
            context,
            title: field.label,
            options: [for (final option in field.options) (option, null)],
            selected: value,
          );
          if (picked != null) change(picked);
        },
      ),
      'color' => PluginRow(
        label: field.label,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Swatch(value as String),
            const SizedBox(width: 8),
            Text(
              value.toUpperCase(),
              style: TextStyle(
                fontSize: 16,
                height: 22 / 16,
                color: EchoColors.of(context).fg2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        chevron: true,
        onTap: () => _edit(context, value, change),
      ),
      _ => PluginRow(
        label: field.label,
        value: value == '' ? context.l10n.pluginEnterValue : value as String,
        valueColor: value == '' ? EchoColors.of(context).fg3 : null,
        chevron: true,
        onTap: () => _edit(context, value as String, change),
      ),
    };
  }

  Future<void> _edit(
    BuildContext context,
    String initial,
    ValueChanged<Object> onChange,
  ) async {
    final color = field.type == 'color';
    final value = await showTextSheet(
      context,
      title: field.label,
      initial: initial,
      hint: color ? '#RRGGBB' : context.l10n.pluginEnterValue,
      maxLength: color ? 9 : 1000,
      allowEmpty: !color,
      accepts: field.accepts,
    );
    if (value != null) onChange(value);
  }
}

/// 颜色参数当前值的小色块。
class _Swatch extends StatelessWidget {
  const _Swatch(this.hex);
  final String hex;

  @override
  Widget build(BuildContext context) {
    final raw = int.parse(hex.substring(1), radix: 16);
    // 八位写法是 #RRGGBBAA。
    final color = Color(
      hex.length == 7 ? raw | 0xff000000 : ((raw & 0xff) << 24) | (raw >> 8),
    );
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: EchoColors.of(context).hair),
      ),
    );
  }
}
