import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../l10n/localization.dart';
import 'player_options.dart';

/// 睡眠定时的选项：关、15/30/60 分钟、本曲完（-1）。
const sleepTimerChoices = [0, 15, 30, 60, -1];

String sleepTimerLabel(AppLocalizations l10n, int minutes) => switch (minutes) {
  0 => l10n.offShort,
  -1 => l10n.endOfTrack,
  _ => l10n.minutesShort(minutes),
};

/// 在当前页面上弹出睡眠定时选项，选中即生效。侧边菜单和全局搜索共用。
Future<void> pickSleepTimer(
  BuildContext context,
  PlayerOptions options, {
  bool includeTrackEnd = true,
}) async {
  final l10n = context.l10n;
  final picked = await showChoiceSheet(
    context,
    title: l10n.sleepTimer,
    options: [
      for (final m in sleepTimerChoices)
        if (includeTrackEnd || m >= 0) ('$m', null),
    ],
    selected: '${options.sleep}',
    optionLabel: (v) => sleepTimerLabel(l10n, int.parse(v)),
  );
  if (picked != null) options.sleep = int.parse(picked);
}
