import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import 'mseb_presets.dart';
import 'playback_dsp_settings.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';

/// 当前参数对应的预设名：内置预设、同值的个人预设，否则「自定义」。
String msebCurrentName(AppLocalizations l10n, SettingsController s) {
  final id = currentMsebPreset(s);
  if (id != 'custom') return msebPresetLabel(l10n, id);
  final values = msebValues(s);
  for (final preset in msebPersonalPresets(s)) {
    if (listEquals(preset.values, values)) return preset.name;
  }
  return l10n.customPreset;
}

/// 「预设 · 温暖 ›」一行，点开预设弹层。
class MsebPresetRow extends StatelessWidget {
  const MsebPresetRow({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final l10n = context.l10n;
    final name = msebCurrentName(l10n, s);
    return PressHighlight(
      semanticLabel: l10n.itemSummary(label, name),
      onTap: () => showEchoSheet<void>(
        context,
        builder: (_) => const _MsebPresetSheet(),
      ),
      child: SettingRowBody(
        label: label,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: SettingValueText(name),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: EchoColors.of(context).fg3,
            ),
          ],
        ),
      ),
    );
  }
}

/// 内置预设在上，个人预设在下。点选即应用并收起；「+」保存当前参数，
/// 「···」重命名或删除，底部从剪贴板导入或复制全部。
class _MsebPresetSheet extends StatefulWidget {
  const _MsebPresetSheet();

  @override
  State<_MsebPresetSheet> createState() => _MsebPresetSheetState();
}

class _MsebPresetSheetState extends State<_MsebPresetSheet> {
  Timer? _close;

  void _apply(List<double> values) {
    EchoHaptics.selectionClick(context);
    applyMsebValues(SettingsScope.read(context), values);
    _close?.cancel();
    _close = Timer(Motion.of(context, const Duration(milliseconds: 220)), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _more(String name) async {
    final l10n = context.l10n;
    final action = await showChoiceSheet(
      context,
      title: name,
      options: [(l10n.rename, null), (l10n.remove, null)],
      selected: '',
    );
    if (!mounted) return;
    if (action == l10n.rename) {
      await renameMsebPreset(context, name);
    } else if (action == l10n.remove) {
      await removeMsebPreset(context, name);
    }
  }

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final l10n = context.l10n;
    final values = msebValues(s);
    final personal = msebPersonalPresets(s);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      child: SheetFrame(
        title: l10n.preset,
        action: EchoIconButton(
          icon: Icons.add_rounded,
          label: l10n.msebSave,
          onTap: () => saveMsebPreset(context),
        ),
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final MapEntry(key: id, value: preset)
                      in builtInMsebPresets.entries)
                    _Option(
                      label: msebPresetLabel(l10n, id),
                      selected: listEquals(preset, values),
                      onTap: () => _apply(preset),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
                    child: Text(
                      l10n.msebMine,
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        color: c.fg3,
                      ),
                    ),
                  ),
                  if (personal.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                      child: Text(
                        l10n.msebEmpty,
                        style: TextStyle(
                          fontSize: 14,
                          height: 20 / 14,
                          color: c.fg3,
                        ),
                      ),
                    ),
                  for (final preset in personal)
                    _Option(
                      label: preset.name,
                      selected: listEquals(preset.values, values),
                      onTap: () => _apply(preset.values),
                      onMore: () => _more(preset.name),
                    ),
                ],
              ),
            ),
          ),
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.line)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _TextLink(
                  l10n.msebImport,
                  onTap: () => importMsebPresets(context),
                ),
                const SizedBox(width: 20),
                _TextLink(
                  l10n.msebExport,
                  onTap: () => exportMsebPresets(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onMore,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: label,
      child: Semantics(
        selected: selected,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: EdgeInsets.only(left: 24, right: onMore == null ? 24 : 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: 22 / 16,
                      color: c.fg,
                    ),
                  ),
                ),
                AnimatedScale(
                  scale: selected ? 1 : .5,
                  duration: Motion.of(context, Motion.medium),
                  curve: Motion.springOf(context),
                  child: AnimatedOpacity(
                    opacity: selected ? 1 : 0,
                    duration: Motion.of(context, Motion.fast),
                    child: Icon(Icons.check_rounded, size: 22, color: c.fg),
                  ),
                ),
                if (onMore case final more?)
                  EchoIconButton(
                    icon: Icons.more_horiz_rounded,
                    label: context.l10n.moreActions,
                    iconSize: 22,
                    color: c.fg2,
                    onTap: more,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TextLink extends StatelessWidget {
  const _TextLink(this.text, {required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .94,
      semanticLabel: text,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: c.fg2,
            decoration: TextDecoration.underline,
            decorationColor: c.fg3,
          ),
        ),
      ),
    );
  }
}
