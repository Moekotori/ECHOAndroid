import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/input_sheet.dart';
import '../../design/pressable.dart';
import '../../design/sheet_frame.dart';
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
    final value = field.type == 'color'
        ? await _pickColor(context, initial)
        : await showTextSheet(
            context,
            title: field.label,
            initial: initial,
            hint: context.l10n.pluginEnterValue,
            maxLength: 1000,
            allowEmpty: true,
            accepts: field.accepts,
          );
    if (value != null && context.mounted && value != initial) onChange(value);
  }

  Future<String?> _pickColor(BuildContext context, String initial) {
    final l = context.l10n;
    var draft = initial;
    String normalize(String text) {
      final value = text.trim();
      return value.startsWith('#') ? value : '#$value';
    }

    const palette = [
      '#D95765',
      '#ED903D',
      '#D8AE35',
      '#319D81',
      '#4586D9',
      '#8871DC',
    ];
    return showEchoSheet<String>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final hex = normalize(draft);
          final valid = field.accepts(hex);
          void choose(String value) {
            if (ModalRoute.isCurrentOf(context) != false &&
                field.accepts(value)) {
              Navigator.pop(context, value);
            }
          }

          return InputSheet(
            title: field.label,
            note: l.pluginColorQuick,
            error: valid || draft.isEmpty ? null : l.pluginColorFormat,
            submit: l.save,
            onSubmit: valid && hex.toUpperCase() != initial.toUpperCase()
                ? () => choose(hex)
                : null,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    for (final color in palette)
                      Tooltip(
                        message: color,
                        child: Pressable(
                          semanticLabel: color,
                          onTap: () => choose(color),
                          child: SizedBox.square(
                            dimension: 44,
                            child: Center(child: _Swatch(color, size: 30)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        initialValue: initial,
                        selectAllOnFocus: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (value) =>
                            update(() => draft = value.trim()),
                        onFieldSubmitted: (raw) => choose(normalize(raw)),
                        decoration: InputDecoration(
                          hintText: '#RRGGBB',
                          prefixIcon: valid
                              ? Center(widthFactor: 1, child: _Swatch(hex))
                              : const Icon(Icons.palette_outlined),
                          filled: true,
                          border: OutlineInputBorder(
                            borderSide: BorderSide.none,
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => choose(field.initial as String),
                      child: Text(l.backgroundTuneReset),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 颜色参数当前值的小色块。
class _Swatch extends StatelessWidget {
  const _Swatch(this.hex, {this.size = 20});
  final double size;
  final String hex;

  @override
  Widget build(BuildContext context) {
    final raw = int.parse(hex.substring(1), radix: 16);
    // 八位写法是 #RRGGBBAA。
    final color = Color(
      hex.length == 7 ? raw | 0xff000000 : ((raw & 0xff) << 24) | (raw >> 8),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: EchoColors.of(context).hair),
      ),
    );
  }
}
