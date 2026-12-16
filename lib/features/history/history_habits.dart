import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import 'history_format.dart';

/// 听歌习惯：一句小结、24 小时分布，以及四张小卡。
class HistoryHabits extends StatelessWidget {
  const HistoryHabits({super.key, required this.report});
  final ListeningReport report;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final hours = report.playsByHour;
    var peak = 0;
    for (var i = 0; i < hours.length; i++) {
      if (hours[i] > hours[peak]) peak = i;
    }
    final persona = peak >= 21 || peak < 4
        ? l10n.historyPersonaNight
        : peak < 10
        ? l10n.historyPersonaMorning
        : l10n.historyPersonaDay;
    final card = c.isDark ? c.surface : const Color(0xFFFFFFFF);
    final locale = l10n.intlLocale;
    final session = report.longestSessionStart;
    final rate = report.completable == 0
        ? null
        : (report.completed / report.completable * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 10),
          child: Text(
            l10n.historyHabits,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -.4,
              color: c.fg,
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.historyInsight(persona, peak),
                style: TextStyle(fontSize: 14, height: 20 / 14, color: c.fg2),
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 64,
                child: _Hours(key: ValueKey(report.range), hours: hours),
              ),
              const SizedBox(height: 6),
              DefaultTextStyle(
                style: TextStyle(fontSize: 10, color: c.fg3),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('0'),
                    Text('6'),
                    Text('12'),
                    Text('18'),
                    Text('23'),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Column(
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _Fact(
                        label: l10n.historyLongestSession,
                        value: historyDuration(l10n, report.longestSessionMs),
                        detail: session == null
                            ? ''
                            : l10n.historySessionFrom(
                                DateFormat.MMMEd(
                                  locale,
                                ).add_Hm().format(session),
                              ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _Fact(
                        label: l10n.historyNewTracks,
                        value: l10n.historyTrackCount(report.newTracks),
                        detail: l10n.historyNewTracksDetail,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _Fact(
                        label: l10n.historyCompletion,
                        value: rate == null ? '—' : '$rate%',
                        detail: switch (report.mostSkipped) {
                          final t? => l10n.historyMostSkipped(t),
                          null => l10n.historyCompletionDetail,
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _Fact(
                        label: l10n.historyActiveDays,
                        value: l10n.historyDaysStat(report.activeDays),
                        detail: switch (report.range.days) {
                          final d? => l10n.historyDaysOf(d),
                          null => '',
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Hours extends StatefulWidget {
  const _Hours({super.key, required this.hours});
  final List<int> hours;

  @override
  State<_Hours> createState() => _HoursState();
}

class _HoursState extends State<_Hours> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _c.value = 1;
    } else if (_c.status == AnimationStatus.dismissed) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _HoursPainter(_c, widget.hours, EchoColors.of(context).fg),
  );
}

class _HoursPainter extends CustomPainter {
  _HoursPainter(this.t, this.hours, this.color) : super(repaint: t);
  final Animation<double> t;
  final List<int> hours;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final max = hours.fold(1, (m, h) => h > m ? h : m);
    const gap = 3.0;
    final w = (size.width - gap * 23) / 24;
    for (var i = 0; i < 24; i++) {
      // 从左到右依次弹起。
      final local = ((t.value * 1.6 - i / 24 * .6)).clamp(0.0, 1.0);
      final grow = Motion.spring.transform(local);
      final f = hours[i] / max;
      final h =
          (f == 0 ? 3.0 : (f * size.height).clamp(6.0, size.height)) * grow;
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(i * (w + gap), size.height - h, w, h),
        const Radius.circular(3),
      );
      canvas.drawRRect(
        r,
        Paint()..color = color.withValues(alpha: .16 + .84 * f),
      );
    }
  }

  @override
  bool shouldRepaint(_HoursPainter old) =>
      old.hours != hours || old.color != color;
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, required this.detail});
  final String label, value, detail;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 92),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.isDark ? c.surface : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: c.fg3)),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -.3,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: c.fg2),
          ),
        ],
      ),
    );
  }
}
