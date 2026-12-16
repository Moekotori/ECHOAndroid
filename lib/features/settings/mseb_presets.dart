import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'playback_dsp_settings.dart';
import 'settings_controller.dart';
import '../../design/echo_dialog.dart';

const builtInMsebPresets = <String, List<double>>{
  'neutral': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'warm': [30, 20, 15, 25, 10, -10, -20, -25, -15, 0],
  'vocal': [0, -10, -10, 10, 40, 20, -20, -15, 10, 15],
  'bass': [10, 50, 35, 15, 0, 0, -10, -10, 10, 10],
  'clear': [-25, 0, -20, -15, 15, 20, 0, -10, 25, 35],
};

String currentMsebPreset(SettingsController settings) {
  final values = msebValues(settings);
  for (final preset in builtInMsebPresets.entries) {
    if (listEquals(preset.value, values)) return preset.key;
  }
  return 'custom';
}

String msebPresetLabel(AppLocalizations l10n, String id) => switch (id) {
  'neutral' => l10n.msebNeutral,
  'warm' => l10n.msebWarm,
  'vocal' => l10n.vocals,
  'bass' => l10n.bass,
  'clear' => l10n.msebClear,
  _ => l10n.customPreset,
};

void applyMsebValues(SettingsController settings, List<double> values) {
  settings.setAll({
    for (final band in PlaybackMsebBand.values)
      'mseb.${band.name}': values[band.index],
  });
}

/// 个人预设：名称与十项参数。
typedef MsebPreset = ({String name, List<double> values});
const _limit = 24;
const _maxName = 40;
const _header = 'ECHOMSEB1';

String _cleanName(String name) => name
    .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f]'), ' ')
    .trim()
    .characters
    .take(_maxName)
    .join();

MsebPreset? _validPreset(String name, List<Object?> values) {
  final cleanName = _cleanName(name);
  if (cleanName.isEmpty ||
      values.length != PlaybackMsebBand.values.length ||
      values.any((value) => value is! num || !value.isFinite)) {
    return null;
  }
  return (
    name: cleanName,
    values: [
      for (final value in values) (value as num).clamp(-100, 100).toDouble(),
    ],
  );
}

List<MsebPreset> _personalPresets(SettingsController settings) {
  try {
    final decoded = jsonDecode(settings.text('msebUserPresets'));
    if (decoded is List) {
      return [
        for (final row in decoded.take(_limit))
          if (row case {
            'name': final String name,
            'values': final List<Object?> values,
          })
            ?_validPreset(name, values),
      ];
    }
  } on FormatException {
    return [];
  }
  return [];
}

void _savePresets(SettingsController settings, List<MsebPreset> presets) {
  settings.set(
    'msebUserPresets',
    jsonEncode([
      for (final preset in presets)
        {'name': preset.name, 'values': preset.values},
    ]),
  );
}

int _nameIndex(List<MsebPreset> presets, String name) => presets.indexWhere(
  (preset) => preset.name.toLowerCase() == name.toLowerCase(),
);

Future<void> saveMsebPreset(BuildContext context) async {
  final settings = SettingsScope.read(context);
  final l10n = context.l10n;
  final values = msebValues(settings);
  final name = await _presetName(context, l10n.msebSave);
  if (name == null || name.isEmpty || !context.mounted) return;
  final presets = _personalPresets(settings);
  final index = _nameIndex(presets, name);
  if (index < 0 && presets.length >= _limit) {
    showEchoToast(context, l10n.msebPresetLimit);
    return;
  }
  if (index >= 0) {
    final replace = await _confirm(context, l10n.msebReplace, name, l10n.save);
    if (replace != true || !context.mounted) return;
    presets[index] = (name: name, values: values);
  } else {
    presets.add((name: name, values: values));
  }
  _savePresets(settings, presets);
}

/// 当前保存的个人预设，按保存顺序；无效项在读取时丢弃。
List<MsebPreset> msebPersonalPresets(SettingsController settings) =>
    _personalPresets(settings);

Future<void> renameMsebPreset(BuildContext context, String name) async {
  final settings = SettingsScope.read(context);
  final l10n = context.l10n;
  final presets = _personalPresets(settings);
  final index = _nameIndex(presets, name);
  if (index < 0) return;
  final next = await _presetName(context, l10n.rename, presets[index].name);
  if (next == null || next.isEmpty || !context.mounted) return;
  final existing = _nameIndex(presets, next);
  if (existing >= 0 && existing != index) {
    showEchoToast(context, l10n.msebNameExists);
    return;
  }
  presets[index] = (name: next, values: presets[index].values);
  _savePresets(settings, presets);
}

Future<void> removeMsebPreset(BuildContext context, String name) async {
  final settings = SettingsScope.read(context);
  final l10n = context.l10n;
  final confirmed = await _confirm(context, l10n.remove, name, l10n.remove);
  if (confirmed != true || !context.mounted) return;
  final presets = _personalPresets(settings);
  final index = _nameIndex(presets, name);
  if (index < 0) return;
  _savePresets(settings, presets..removeAt(index));
}

Future<String?> _presetName(
  BuildContext context,
  String title, [
  String draft = '',
]) {
  final l10n = context.l10n;
  return showEchoDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: draft,
        autofocus: true,
        maxLength: _maxName,
        decoration: InputDecoration(labelText: l10n.msebPresetName),
        onChanged: (value) => draft = value,
        onFieldSubmitted: (value) => Navigator.pop(dialog, _cleanName(value)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, _cleanName(draft)),
          child: Text(l10n.save),
        ),
      ],
    ),
  );
}

Future<bool?> _confirm(
  BuildContext context,
  String title,
  String name,
  String action,
) => showEchoDialog<bool>(
  context: context,
  builder: (dialog) => AlertDialog(
    title: Text(title),
    content: Text(name),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialog),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(dialog, true),
        child: Text(action),
      ),
    ],
  ),
);

Future<void> exportMsebPresets(BuildContext context) async {
  final presets = _personalPresets(SettingsScope.read(context));
  final l10n = context.l10n;
  if (presets.isEmpty) {
    showEchoToast(context, l10n.msebEmpty);
    return;
  }
  await Clipboard.setData(
    ClipboardData(
      text: [
        _header,
        for (final preset in presets)
          '${Uri.encodeQueryComponent(preset.name)}\t${preset.values.join(',')}',
      ].join('\n'),
    ),
  );
  if (context.mounted) showEchoToast(context, l10n.msebCopied);
}

Future<void> importMsebPresets(BuildContext context) async {
  final settings = SettingsScope.read(context);
  final l10n = context.l10n;
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  if (!context.mounted) return;
  try {
    if (text.length > 32768 || utf8.encode(text).length > 32768) {
      throw const FormatException('Invalid preset size');
    }
    final lines = const LineSplitter().convert(text.trim());
    if (lines.length < 2 || lines.first.trim() != _header) {
      throw const FormatException('Invalid preset header');
    }
    final presets = _personalPresets(settings);
    final imported = lines
        .skip(1)
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (presets.length + imported.length > _limit) {
      showEchoToast(context, l10n.msebPresetLimit);
      return;
    }
    for (final row in imported) {
      final cells = row.split('\t');
      if (cells.length != 2) throw const FormatException('Invalid preset');
      final preset = _validPreset(
        Uri.decodeQueryComponent(cells.first),
        cells.last.split(',').map(double.tryParse).toList(),
      );
      if (preset == null) throw const FormatException('Invalid preset');
      var name = preset.name;
      var suffix = 2;
      while (_nameIndex(presets, name) >= 0) {
        final ending = ' (${suffix++})';
        name =
            '${preset.name.characters.take(_maxName - ending.length).join()}$ending';
      }
      presets.add((name: name, values: preset.values));
    }
    _savePresets(settings, presets);
    showEchoToast(context, l10n.msebImported);
  } on FormatException {
    showEchoToast(context, l10n.msebInvalid);
  } on ArgumentError {
    showEchoToast(context, l10n.msebInvalid);
  }
}
