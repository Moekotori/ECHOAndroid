import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/icon_button.dart';
import '../../design/press_highlight.dart';
import '../../design/sheet_frame.dart';
import '../../design/text_sheet.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../player/player_options.dart';
import 'output_info.dart';
import 'output_sound_profiles.dart';
import 'preset_name_sheet.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';
import 'sound_audition_sheet.dart';

String soundSchemeDetail(BuildContext context) =>
    OutputSoundProfiles(SettingsScope.of(context)).activeName ??
    context.l10n.soundSchemeUnsaved;

Future<void> openSoundSchemes(BuildContext context) {
  final options = PlayerOptionsScope.maybeOf(context);
  return showEchoSheet<void>(
    context,
    builder: (_) => _SoundSchemesSheet(options),
  );
}

String? _routeOf(BuildContext context) {
  final player = PlayerScope.of(context);
  return player.nativeState.audioRouteKey ??
      (!player.isNative && const bool.fromEnvironment('ECHO_PREVIEW')
          ? 'preview-output'
          : null);
}

class _SoundSchemesSheet extends StatelessWidget {
  const _SoundSchemesSheet(this.options);

  final PlayerOptions? options;

  Future<void> _save(BuildContext context) async {
    final name = await showTextSheet(
      context,
      title: context.l10n.soundSchemeSave,
      initial: '',
      suggestion: nextPresetName(
        context.l10n.soundSchemes,
        OutputSoundProfiles(SettingsScope.read(context)).names,
      ),
      invalidMessage: context.l10n.soundSchemeTaken,
      accepts: (name) => !OutputSoundProfiles(
        SettingsScope.read(context),
      ).names.contains(name),
    );
    if (name != null && context.mounted) {
      OutputSoundProfiles(SettingsScope.read(context)).save(name);
    }
  }

  Future<void> _manage(BuildContext context, String name) async {
    final l = context.l10n;
    final action = await showChoiceSheet(
      context,
      title: name,
      selected: '',
      options: [
        (l.soundSchemeUpdate, null),
        (l.rename, null),
        (l.remove, null),
      ],
    );
    if (!context.mounted) return;
    if (action == l.soundSchemeUpdate) {
      final profiles = OutputSoundProfiles(SettingsScope.read(context));
      if (profiles.names.contains(name)) profiles.save(name);
    } else if (action == l.rename) {
      final replacement = await showTextSheet(
        context,
        title: l.rename,
        initial: name,
        invalidMessage: context.l10n.soundSchemeTaken,
        accepts: (name) => !OutputSoundProfiles(
          SettingsScope.read(context),
        ).names.contains(name),
      );
      if (replacement != null && context.mounted) {
        OutputSoundProfiles(
          SettingsScope.read(context),
        ).rename(name, replacement);
      }
    } else if (action == l.remove) {
      OutputSoundProfiles(
        SettingsScope.read(context),
      ).remove(name, _routeOf(context));
    }
  }

  Future<void> _chooseDefault(BuildContext context, String route) async {
    final l = context.l10n;
    final settings = SettingsScope.read(context);
    final profiles = OutputSoundProfiles(settings);
    final choice = await showChoiceSheet(
      context,
      title: l.soundSchemeDeviceDefault,
      note: OutputInfo.of(context).device,
      selected: profiles.defaultChoice(route),
      optionLabel: (choice) => _defaultLabel(l, choice),
      options: [
        ('', null),
        if (profiles.hasLegacy(route)) (OutputSoundProfiles.legacyChoice, null),
        for (final name in profiles.names) (name, null),
      ],
    );
    if (choice != null && context.mounted && _routeOf(context) == route) {
      OutputSoundProfiles(settings).setDefault(route, choice);
    }
  }

  String _defaultLabel(AppLocalizations l, String choice) => switch (choice) {
    '' => l.soundSchemeNoDefault,
    OutputSoundProfiles.legacyChoice => l.soundSchemeLegacy,
    _ => choice,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final settings = SettingsScope.of(context);
    final profiles = OutputSoundProfiles(settings);
    final activeName = profiles.activeName;
    final route = _routeOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      child: SheetFrame(
        title: l.soundSchemes,
        children: [
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                if (supportsSoundAudition)
                  PressHighlight(
                    onTap: () => openSoundAudition(context, options),
                    child: SettingRowBody(
                      label: l.soundAudition,
                      leading: const SettingTile(
                        icon: Icons.compare_arrows_rounded,
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: EchoColors.of(context).fg3,
                      ),
                    ),
                  ),
                if (profiles.names.length < OutputSoundProfiles.maxSchemes)
                  PressHighlight(
                    onTap: () => _save(context),
                    child: SettingRowBody(
                      label: l.soundSchemeSave,
                      leading: const SettingTile(icon: Icons.add_rounded),
                    ),
                  ),
                for (final name in profiles.names)
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          selected: name == activeName,
                          child: PressHighlight(
                            onTap: () {
                              OutputSoundProfiles(settings).apply(name);
                              Navigator.of(context).pop();
                            },
                            child: SettingRowBody(
                              label: name,
                              leading: SettingTile(
                                icon: name == activeName
                                    ? Icons.check_rounded
                                    : Icons.tune_rounded,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: EchoIconButton(
                          icon: Icons.more_horiz_rounded,
                          label: l.itemSummary(
                            l.outputSoundProfileManage,
                            name,
                          ),
                          onTap: () => _manage(context, name),
                        ),
                      ),
                    ],
                  ),
                if (route != null &&
                    (profiles.names.isNotEmpty || profiles.hasLegacy(route)))
                  PressHighlight(
                    onTap: () => _chooseDefault(context, route),
                    child: SettingRowBody(
                      label: l.soundSchemeDeviceDefault,
                      sub: l.itemSummary(
                        OutputInfo.of(context).device,
                        _defaultLabel(l, profiles.defaultChoice(route)),
                      ),
                      leading: const SettingTile(icon: Icons.speaker_rounded),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: EchoColors.of(context).fg3,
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
