import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/press_highlight.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';

Future<void> openScanRules(
  BuildContext context,
  LocalImportSettings settings,
) async {
  try {
    final rules = await settings.read();
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceScanRulesPage(initial: rules, settings: settings),
      ),
    );
  } on Exception {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }
}

class DeviceScanRulesPage extends StatefulWidget {
  const DeviceScanRulesPage({
    super.key,
    required this.initial,
    required this.settings,
  });
  final ScanRules initial;
  final LocalImportSettings settings;
  @override
  State<DeviceScanRulesPage> createState() => _DeviceScanRulesPageState();
}

class _DeviceScanRulesPageState extends State<DeviceScanRulesPage> {
  late var duration = widget.initial.minDurationMs;
  late var size = widget.initial.minSizeBytes;
  late var hidden = widget.initial.excludeHiddenFolders;
  late var nonMusic = widget.initial.excludeNonMusicFolders;
  late final allow = _field(widget.initial.allowedExtensions, ', ');
  late final block = _field(widget.initial.blockedExtensions, ', ');
  late final paths = _field(widget.initial.excludedRelativePaths, '\n');
  late final names = _field(widget.initial.excludedNameKeywords, '\n');
  ({String block, String names, String paths})? _cleared;
  bool busy = false;
  TextEditingController _field(List<String> items, String separator) =>
      TextEditingController(text: items.join(separator));

  @override
  void dispose() {
    for (final field in [allow, block, paths, names]) {
      field.dispose();
    }
    super.dispose();
  }

  List<String> _list(TextEditingController field, Pattern separator) => field
      .text
      .split(separator)
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      await widget.settings.save(
        ScanRules(
          minDurationMs: duration,
          minSizeBytes: size,
          excludeHiddenFolders: hidden,
          excludeNonMusicFolders: nonMusic,
          allowedExtensions: _list(allow, RegExp(r'[\s,;]+')),
          blockedExtensions: _list(block, RegExp(r'[\s,;]+')),
          excludedRelativePaths: _list(paths, '\n'),
          excludedNameKeywords: _list(names, '\n'),
        ),
      );
      if (mounted) Navigator.pop(context);
    } on Exception {
      if (mounted) {
        setState(() => busy = false);
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    }
  }

  Future<void> _pickPath() async {
    try {
      final path = await widget.settings.chooseExcludedPath();
      if (path != null && mounted) {
        paths.text = {..._list(paths, '\n'), path}.join('\n');
      }
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.scanInvalidFolder);
    }
  }

  void _selectPreset(int preset) {
    setState(() {
      final all = preset == 1;
      duration = all ? 0 : 30000;
      size = all ? 0 : 102400;
      hidden = nonMusic = !all;
      allow.text = preset == 2
          ? 'flac, ape, wv, tta, tak, wav, w64, aiff, aif, aifc, dsf, dff, dsd, alac'
          : '';
      if (all && [block, names, paths].any((c) => c.text.trim().isNotEmpty)) {
        _cleared = (block: block.text, names: names.text, paths: paths.text);
        block.clear();
        names.clear();
        paths.clear();
      }
    });
  }

  void _restoreExclusions() {
    final old = _cleared;
    if (old == null) return;
    setState(() {
      // Keep any changes made after applying the preset.
      for (final (field, previous, separator) in [
        (block, old.block, ', '),
        (names, old.names, '\n'),
        (paths, old.paths, '\n'),
      ]) {
        field.text = [
          previous,
          field.text,
        ].where((s) => s.isNotEmpty).join(separator);
      }
      _cleared = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    Widget input(String label, TextEditingController c) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: TextField(
        controller: c,
        minLines: 1,
        maxLines: 4,
        decoration: InputDecoration(labelText: label),
      ),
    );
    Widget number(
      String label,
      int value,
      Map<int, String> choices,
      ValueChanged<int> change,
    ) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      trailing: DropdownButton<int>(
        value: value,
        items: [
          for (final e in choices.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) {
          if (v != null) setState(() => change(v));
        },
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(l.scanRulesTitle),
        actions: [
          TextButton(onPressed: busy ? null : _save, child: Text(l.save)),
        ],
      ),
      body: AbsorbPointer(
        absorbing: busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(l.scanRuleHint),
            PopupMenuButton<int>(
              onSelected: _selectPreset,
              itemBuilder: (_) => [
                for (final e in [
                  l.scanDefault,
                  l.scanEverything,
                  l.scanLossless,
                ].indexed)
                  PopupMenuItem(value: e.$1, child: Text(e.$2)),
              ],
              child: ListTile(
                title: Text(l.scanPresets),
                trailing: const Icon(Icons.expand_more),
              ),
            ),
            if (_cleared != null) ...[
              Text(l.scanExceptionsCleared),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _restoreExclusions,
                  child: Text(l.scanKeepExclusions),
                ),
              ),
            ],
            number(l.ignoreShorterThan, duration, {
              duration: '$duration ms',
              0: l.scanAllSizes,
              30000: '30 s',
              60000: '60 s',
            }, (v) => duration = v),
            number(l.scanMinSize, size, {
              size: '$size B',
              0: l.scanAllSizes,
              102400: '100 KiB',
              1048576: '1 MiB',
            }, (v) => size = v),
            SwitchListTile(
              title: Text(l.scanHidden),
              value: hidden,
              onChanged: (v) => setState(() => hidden = v),
            ),
            SwitchListTile(
              title: Text(l.scanNonMusic),
              value: nonMusic,
              onChanged: (v) => setState(() => nonMusic = v),
            ),
            input(l.scanAllow, allow),
            input(l.scanBlock, block),
            input(l.scanNames, names),
            input(l.scanPaths, paths),
            TextButton(onPressed: _pickPath, child: Text(l.scanAddPath)),
          ],
        ),
      ),
    );
  }
}

/// 单个目录的扫描规则：自动重扫、歌单导入和忽略的子目录。保存返回新规则，取消返回 null。
Future<FolderScanRules?> editFolderRules(
  BuildContext context,
  String path,
  FolderScanRules initial,
) => showEchoSheet<FolderScanRules>(
  context,
  builder: (_) => _FolderRulesSheet(path: path, initial: initial),
);

class _FolderRulesSheet extends StatefulWidget {
  const _FolderRulesSheet({required this.path, required this.initial});
  final String path;
  final FolderScanRules initial;

  @override
  State<_FolderRulesSheet> createState() => _FolderRulesSheetState();
}

class _FolderRulesSheetState extends State<_FolderRulesSheet> {
  late var _watch = widget.initial.watch;
  late var _itunes = widget.initial.importITunes;
  late var _other = widget.initial.importOtherPlaylists;
  late final _ignored = TextEditingController(
    text: widget.initial.ignoredPaths,
  );

  @override
  void dispose() {
    _ignored.dispose();
    super.dispose();
  }

  Widget _toggle(String label, bool value, ValueChanged<bool> set) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: () => setState(() => set(!value)),
      semanticLabel: label,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 20, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
              ),
            ),
            const SizedBox(width: 12),
            EchoSwitch(
              value: value,
              onChanged: (v) => setState(() => set(v)),
              activeColor: c.fg,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetFrame(
        title: l.scanFolderRules,
        note: widget.path,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _toggle(l.scanFolderWatch, _watch, (v) => _watch = v),
                  _toggle(l.scanITunes, _itunes, (v) => _itunes = v),
                  _toggle(l.scanOtherLists, _other, (v) => _other = v),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: c.fg.withValues(alpha: .06),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: TextField(
                        controller: _ignored,
                        minLines: 2,
                        maxLines: 5,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(2048),
                        ],
                        cursorColor: c.fg,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.4,
                          color: c.fg,
                        ),
                        decoration: InputDecoration.collapsed(
                          hintText: l.scanIgnoredPaths,
                          hintStyle: TextStyle(fontSize: 15, color: c.fg3),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SheetButton(
                  label: l.cancel,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                SheetButton(
                  label: l.save,
                  primary: true,
                  onTap: () => Navigator.of(context).pop(
                    FolderScanRules(
                      watch: _watch,
                      importITunes: _itunes,
                      importOtherPlaylists: _other,
                      ignoredPaths: _ignored.text,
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
