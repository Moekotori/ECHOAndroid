import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import 'home_feed.dart';
import '../../design/glass.dart';

/// 近 7 天听歌卡：总时长、和之前 7 天对比、七天柱状图，最右一根是今天。
class ListeningWeekCard extends StatelessWidget {
  const ListeningWeekCard({
    super.key,
    required this.week,
    this.today,
    this.tall = false,
  });
  final ListeningWeek week;

  /// 平板横屏放在「常听的歌」旁：竖排，柱状图铺满卡片下半部分，高度由外层给定。
  final bool tall;

  /// 今天是周几，1 为周一，用来给柱子标星期。为空取当前日期。
  final int? today;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final mins = week.minutes;
    final n = mins.length;
    final todayIndex = (today ?? DateTime.now().weekday) - 1;
    final narrowDays = MaterialLocalizations.of(context).narrowWeekdays;
    int dayOf(int i) => (todayIndex - (n - 1 - i)) % 7;
    final dayFormat = DateFormat.EEEE(l10n.intlLocale);
    final monday = DateTime.utc(2024, 1, 1);
    String dayLabel(int i) =>
        dayFormat.format(monday.add(Duration(days: dayOf(i))));
    final peak = mins.fold(1, (a, b) => a > b ? a : b);
    final prev = week.previousMinutes;
    final delta = prev == 0 ? null : ((week.total - prev) / prev * 100).round();
    final trackCount = l10n.trackCount(week.tracks);
    final difference = delta == null
        ? null
        : NumberFormat.percentPattern(
            l10n.intlLocale,
          ).format(delta.abs() / 100);

    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.lastSevenDays,
          style: TextStyle(fontSize: tall ? 14 : 13, color: c.fg2),
        ),
        SizedBox(height: tall ? 8 : 6),
        Text(
          l10n.formatMinutes(week.total),
          style: TextStyle(
            fontSize: tall ? 34 : 24,
            height: 1.25,
            fontWeight: FontWeight.w800,
            letterSpacing: tall ? -.8 : -.5,
            color: c.fg,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        SizedBox(height: tall ? 8 : 6),
        Text(
          delta == null
              ? trackCount
              : l10n.weekComparison(
                  trackCount,
                  delta >= 0
                      ? l10n.weekUp(difference!)
                      : l10n.weekDown(difference!),
                ),
          style: TextStyle(fontSize: tall ? 13.5 : 12.5, color: c.fg3),
        ),
      ],
    );
    Widget bar(int i, {required double maxH, required double width}) => _Bar(
      label: i == n - 1 ? l10n.todayShort : narrowDays[(dayOf(i) + 1) % 7],
      fraction: mins[i] / peak,
      today: i == n - 1,
      maxH: maxH,
      width: width,
      semantic: l10n.dayListeningDuration(
        i == n - 1 ? l10n.todayLabel : dayLabel(i),
        l10n.durationMinutes(mins[i]),
      ),
    );

    if (tall) {
      return GlassCard(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
        radius: 20,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary,
            const SizedBox(height: 18),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final maxH = (box.maxHeight - 22).clamp(8.0, 160.0);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < n; i++)
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: bar(i, maxH: maxH, width: 18),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: GlassCard(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        radius: 20,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: summary),
            const SizedBox(width: 12),
            SizedBox(
              height: 86,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < n; i++)
                    Padding(
                      padding: EdgeInsets.only(left: i == 0 ? 0 : 7),
                      child: bar(i, maxH: 60, width: 10),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.label,
    required this.fraction,
    required this.today,
    required this.semantic,
    required this.maxH,
    required this.width,
  });
  final String label, semantic;
  final double fraction, maxH, width;
  final bool today;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final h = (fraction * maxH).clamp(4.0, maxH);
    return Semantics(
      label: semantic,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 4, end: h),
            duration: Motion.of(context, const Duration(milliseconds: 620)),
            curve: Motion.emphasized,
            builder: (context, v, _) => Container(
              width: width,
              height: v,
              decoration: BoxDecoration(
                color: today ? c.fg : c.fg.withValues(alpha: .2),
                borderRadius: BorderRadius.circular(width / 2),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              height: 14 / 10.5,
              fontWeight: today ? FontWeight.w700 : FontWeight.w400,
              color: today ? c.fg : c.fg3,
            ),
          ),
        ],
      ),
    );
  }
}
