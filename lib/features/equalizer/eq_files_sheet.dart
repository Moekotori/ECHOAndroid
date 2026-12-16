import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/presence.dart';
import '../../design/sheet_frame.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart';
import '../settings/parametric_equalizer.dart';
import '../settings/portable_equalizer_presets.dart';
import '../settings/settings_controller.dart';

Future<void> showEqFiles(BuildContext context) =>
    showEchoSheet<void>(context, builder: (_) => const _EqFilesSheet());

class _EqFilesSheet extends StatefulWidget {
  const _EqFilesSheet();

  @override
  State<_EqFilesSheet> createState() => _EqFilesSheetState();
}

class _EqFilesSheetState extends State<_EqFilesSheet> {
  static const _files = AndroidEqFiles();
  bool _busy = false;
  bool _pc = false;
  bool _exporting = false;
  Set<String> _selected = {};

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.eqFilesFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(SettingsController settings) => _perform(() async {
    final incoming = await _files.pick();
    if (!mounted || incoming == null || incoming.isEmpty) return;
    final l = context.l10n;
    final labels = {
      'Add': l.eqImportKeepBoth,
      'Skip': l.eqImportSkip,
      'Replace': l.eqImportReplace,
    };
    final policy = await showChoiceSheet(
      context,
      title: l.eqImportFile,
      note: incoming.map((row) => row['name']).join(' · '),
      selected: 'Add',
      options: [for (final label in labels.keys) (label, null)],
      optionLabel: (id) => labels[id]!,
    );
    if (!mounted || policy == null) return;
    final current = portableEqPresets(settings);
    final merged = await _files.merge(
      current: current,
      incoming: incoming,
      policy: policy,
    );
    if (!mounted) return;
    settings.set(portableEqBank, jsonEncode(merged));
    showEchoToast(context, l.eqImportDone);
  });

  List<Map<String, Object?>> _exports(
    SettingsController settings,
    List<Map<String, Object?>> imported,
  ) {
    final current = activePortableEq(settings);
    return [
      if (current == null)
        {
          'id': 'current',
          'name': context.l10n.eqCurrentCurve,
          'gains': eqGains(settings),
          'preampDb': settings.number('eqPreamp'),
          if (settings.flag('peqEnabled'))
            'bands': [
              for (final band in peqBandsOf(settings))
                {
                  'type': peqKind(band.type),
                  'frequencyHz': band.frequencyHz,
                  'gainDb': band.gainDb,
                  'q': band.q,
                },
            ],
        },
      ...imported,
      for (final preset in eqUserPresets(settings))
        {
          'id': preset.id,
          'name': preset.id.substring(eqUserPrefix.length),
          'gains': preset.gains,
        },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final settings = SettingsScope.of(context);
    final imported = portableEqPresets(settings);
    final active = activePortableEq(settings);
    final exports = _exports(settings, imported);
    return SheetFrame(
      title: _exporting ? l.eqExportFile : l.eqPresetFiles,
      children: [
        BusyBar(busy: _busy),
        // 导出模式才有的格式开关，进出导出时展开、收起。
        Presence(
          visible: _exporting,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: SwitchListTile(
              title: const Text('ECHO PC JSON'),
              subtitle: Text(l.eqPcExportDetail),
              value: _pc,
              onChanged: _busy ? null : (value) => setState(() => _pc = value),
            ),
          ),
        ),
        // 已导入列表与导出勾选列表、两组按钮之间淡入淡出，高度一并过渡。
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .38,
          ),
          child: Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: ListView(
              key: ValueKey(_exporting),
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              children: [
                if (_exporting)
                  for (final row in exports)
                    CheckboxListTile(
                      title: Text(row['name'] as String),
                      value: _selected.contains(row['id']),
                      onChanged: _busy
                          ? null
                          : (checked) => setState(() {
                              final id = row['id'] as String;
                              if (checked == true) {
                                _selected.add(id);
                              } else {
                                _selected.remove(id);
                              }
                            }),
                    )
                else
                  for (final row in imported)
                    ListTile(
                      title: Text(row['name'] as String),
                      selected: row['id'] == active?['id'],
                      onTap: _busy
                          ? null
                          : () {
                              settings.setAll({
                                portableEqActive: row['id'] as String,
                                'eqOn': true,
                              });
                              Navigator.pop(context);
                            },
                      trailing: IconButton(
                        tooltip: l.remove,
                        onPressed: _busy ? null : () => _remove(settings, row),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Swap(
            alignment: Alignment.centerRight,
            child: Wrap(
              key: ValueKey(_exporting),
              alignment: WrapAlignment.end,
              spacing: 12,
              children: [
                if (_exporting) ...[
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _exporting = false),
                    child: Text(l.back),
                  ),
                  FilledButton(
                    onPressed:
                        _busy || _selected.isEmpty || _selected.length > 64
                        ? null
                        : () => _perform(() async {
                            final saved = await _files.save(
                              exports
                                  .where((row) => _selected.contains(row['id']))
                                  .toList(),
                              pcJson: _pc,
                            );
                            if (context.mounted && saved)
                              Navigator.pop(context);
                          }),
                    child: Text(l.eqExportFile),
                  ),
                ] else ...[
                  TextButton(
                    onPressed: _busy ? null : () => _import(settings),
                    child: Text(l.eqImportFile),
                  ),
                  FilledButton(
                    onPressed: _busy || exports.isEmpty
                        ? null
                        : () => setState(() {
                            _exporting = true;
                            _selected = {
                              if (active != null)
                                active['id'] as String
                              else
                                'current',
                            };
                          }),
                    child: Text(l.eqExportFile),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _remove(
    SettingsController settings,
    Map<String, Object?> row,
  ) async {
    final l = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.remove),
        content: Text(row['name'] as String),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l.remove),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    settings.setAll({
      portableEqBank: jsonEncode(
        portableEqPresets(
          settings,
        ).where((saved) => saved['id'] != row['id']).toList(),
      ),
      if (activePortableEq(settings)?['id'] == row['id']) portableEqActive: '',
    });
  }
}
