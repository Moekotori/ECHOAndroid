import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';

/// 「3 小时 50 分」「42 分钟」。
String historyDuration(AppLocalizations l10n, int ms) {
  final minutes = (ms / 60000).round();
  if (minutes < 60) return l10n.historyDurationM(minutes);
  return l10n.historyDurationHm(
    NumberFormat.decimalPattern(l10n.intlLocale).format(minutes ~/ 60),
    minutes % 60,
  );
}

String historyPlays(AppLocalizations l10n, int plays) => l10n.historyPlays(
  NumberFormat.decimalPattern(l10n.intlLocale).format(plays),
);

String historyRangeLabel(AppLocalizations l10n, ListeningRange r) =>
    switch (r) {
      ListeningRange.week => l10n.historyRangeWeek,
      ListeningRange.month => l10n.historyRangeMonth,
      ListeningRange.year => l10n.historyRangeYear,
      ListeningRange.all => l10n.historyRangeAll,
    };

/// 柱子下方的短标签：按天是星期或日期，按月是月份，按年是年份。
String historyBucketLabel(
  BuildContext context,
  ListeningRange r,
  DateTime start,
) {
  final locale = context.l10n.intlLocale;
  return switch (r) {
    ListeningRange.week => DateFormat.E(locale).format(start),
    ListeningRange.month => '${start.day}',
    ListeningRange.year => DateFormat.MMM(locale).format(start),
    ListeningRange.all => '${start.year}',
  };
}

/// 点柱子时的提示：「12月3日 · 1 小时 20 分」。
String historyBucketTip(
  BuildContext context,
  ListeningRange r,
  ListeningBucket b,
) {
  final locale = context.l10n.intlLocale;
  final when = switch (r) {
    ListeningRange.week ||
    ListeningRange.month => DateFormat.MMMd(locale).format(b.start),
    ListeningRange.year => DateFormat.yMMM(locale).format(b.start),
    ListeningRange.all => '${b.start.year}',
  };
  return '$when · ${historyDuration(context.l10n, b.listenedMs)}';
}

/// 时间线的分组标题：今天、昨天，或「12月1日 周一」。
String historyDayLabel(BuildContext context, DateTime day, DateTime now) {
  final l10n = context.l10n;
  final today = DateTime(now.year, now.month, now.day);
  final d = DateTime(day.year, day.month, day.day);
  final diff = today.difference(d).inDays;
  if (diff == 0) return l10n.historyToday;
  if (diff == 1) return l10n.historyYesterday;
  return DateFormat.MMMEd(l10n.intlLocale).format(d);
}

String historyClock(BuildContext context, DateTime t) =>
    DateFormat.Hm(context.l10n.intlLocale).format(t);
