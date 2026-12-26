import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../design/segmented_switch.dart';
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
  static const _limit = 64;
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
    final current = portableEqPresets(settings);
    // 也检查同一个文件内部的重名。没有冲突时仍让原生按 Add 合并，绝不默认覆盖。
    final names = {
      for (final row in current) (row['name'] as String).trim().toLowerCase(),
    };
    final conflicts = <String>[];
    for (final row in incoming) {
      final name = (row['name'] as String).trim();
      if (!names.add(name.toLowerCase())) conflicts.add(name);
    }
    var policy = 'Add';
    if (conflicts.isNotEmpty) {
      final labels = {
        'Add': l.eqImportKeepBoth,
        'Skip': l.eqImportSkip,
        'Replace': l.eqImportReplace,
      };
      final choice = await showChoiceSheet(
        context,
        title: l.eqImportConflict(conflicts.length),
        note: conflicts.take(2).join(' · ') + (conflicts.length > 2 ? '…' : ''),
        selected: 'Add',
        options: [for (final label in labels.keys) (label, null)],
        optionLabel: (id) => labels[id]!,
      );
      if (!mounted || choice == null) return;
      policy = choice;
      if (policy == 'Skip' && conflicts.length == incoming.length) {
        showEchoToast(context, l.eqImportSkipped);
        return;
      }
    }
    final total =
        current.length +
        incoming.length -
        (policy == 'Add' ? 0 : conflicts.length);
    if (total > _limit) {
      showEchoToast(context, l.eqImportLimit(_limit));
      return;
    }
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
    final c = EchoColors.of(context);
    final rows = _exporting ? exports : imported;
    final selected = exports
        .where((row) => _selected.contains(row['id']))
        .toList();
    final atLimit = selected.length >= _limit;
    final all = selected.length == exports.length || atLimit;
    return SheetFrame(
      title: _exporting ? l.eqExportFile : l.eqPresetFiles,
      note: !_exporting && imported.isEmpty ? l.eqImportEmpty : null,
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          heightFactor: 1,
          child: Wrap(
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
                      _busy || selected.isEmpty || selected.length > _limit
                      ? null
                      : () => _perform(() async {
                          final saved = await _files.save(
                            selected,
                            pcJson: _pc,
                          );
                          if (context.mounted && saved) Navigator.pop(context);
                        }),
                  child: Text(l.eqExportFile),
                ),
              ] else ...[
                TextButton(
                  onPressed: _busy || exports.isEmpty
                      ? null
                      : () => setState(() {
                          _exporting = true;
                          _selected = {active?['id'] as String? ?? 'current'};
                        }),
                  child: Text(l.eqExportFile),
                ),
                FilledButton(
                  onPressed: _busy ? null : () => _import(settings),
                  child: Text(l.eqImportFile),
                ),
              ],
            ],
          ),
        ),
      ),
      children: [
        // 等待用户选择重名策略时暂停进度动画。
        BusyBar(busy: _busy && ModalRoute.isCurrentOf(context) != false),
        if (_exporting)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                IgnorePointer(
                  ignoring: _busy,
                  child: SegmentedSwitch(
                    segments: [(l.eqBundleFormat, null), ('PC JSON', null)],
                    index: _pc ? 1 : 0,
                    onChanged: (i) => setState(() => _pc = i == 1),
                  ),
                ),
                if (_pc || exports.length > _limit)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      [
                        if (_pc) l.eqPcExportDetail,
                        if (exports.length > _limit) l.eqFileLimit(_limit),
                      ].join(' '),
                      style: TextStyle(fontSize: 13, color: c.fg2),
                    ),
                  ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        l.eqFileCount(selected.length),
                        style: TextStyle(color: c.fg2),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              // 超过单包上限时保留手选项，再按显示顺序补满剩余名额。
                              _selected = all
                                  ? {}
                                  : <String>{
                                      for (final row in selected)
                                        row['id'] as String,
                                      for (final row in exports)
                                        row['id'] as String,
                                    }.take(_limit).toSet();
                            }),
                      child: Text(
                        all
                            ? l.playlistClearSelection
                            : exports.length > _limit
                            ? l.eqFileFill(_limit)
                            : l.playlistSelectAll,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (rows.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .38,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: ListView.builder(
                key: ValueKey(_exporting),
                primary: false,
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final id = row['id'] as String;
                  final title = Text(row['name'] as String);
                  if (_exporting) {
                    final checked = _selected.contains(id);
                    return CheckboxListTile(
                      title: title,
                      value: checked,
                      onChanged: _busy || (!checked && atLimit)
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                if (_selected.length < _limit) {
                                  _selected.add(id);
                                }
                              } else {
                                _selected.remove(id);
                              }
                            }),
                    );
                  }
                  return ListTile(
                    title: title,
                    selected: id == active?['id'],
                    leading: Icon(
                      id == active?['id']
                          ? Icons.check_rounded
                          : Icons.tune_rounded,
                    ),
                    onTap: _busy
                        ? null
                        : () {
                            settings.setAll({
                              portableEqActive: id,
                              'eqOn': true,
                            });
                            Navigator.pop(context);
                          },
                    trailing: IconButton(
                      tooltip: l.remove,
                      onPressed: _busy ? null : () => _remove(settings, row),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  );
                },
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
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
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
