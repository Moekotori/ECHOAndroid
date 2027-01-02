import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/spring_chime/art.dart';
import '../../l10n/localization.dart';
import 'home_feed.dart';

/// 本机页顶部的问候：按时段问好，下面一行本周听歌摘要。
class HomeGreeting extends StatelessWidget {
  const HomeGreeting({super.key, this.week, this.now});
  final ListeningWeek? week;

  /// 测试或样例固定时间用；为空取当前时间。
  final DateTime? now;

  static String greetingFor(int hour, AppLocalizations l10n) => switch (hour) {
    < 5 => l10n.lateNightGreeting,
    < 11 => l10n.morningGreeting,
    < 13 => l10n.middayGreeting,
    < 18 => l10n.afternoonGreeting,
    _ => l10n.eveningGreeting,
  };

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final at = now ?? DateTime.now();
    final total = week?.total ?? 0;
    final greeting = Text(
      greetingFor(at.hour, l10n),
      style: TextStyle(
        fontSize: c.springChime ? 23 : 28,
        height: 34 / 28,
        fontWeight: FontWeight.w800,
        letterSpacing: -.6,
        color: c.fg,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (c.springChime)
            LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .68),
                    child: greeting,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: SpringArt(
                      'blossom-trail',
                      height: 30,
                      fit: BoxFit.contain,
                      alignment: Alignment.centerRight,
                      decodeWidth: 864,
                    ),
                  ),
                ],
              ),
            )
          else
            greeting,
          if (total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.homeListeningSummary(
                  l10n.formatMinutes(total),
                  // 窄屏换行时，让数量和单位留在同一行。
                  l10n.trackCount(week!.tracks).replaceAll(' ', '\u00a0'),
                ),
                style: TextStyle(fontSize: 14, height: 20 / 14, color: c.fg2),
              ),
            ),
        ],
      ),
    );
  }
}
