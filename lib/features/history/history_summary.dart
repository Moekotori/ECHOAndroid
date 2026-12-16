import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import 'history_format.dart';

/// 总览：大字总时长（换时段时数字滚动过去）、与上一时段对比、首数天数艺人数，
/// 下面是一排柱子（换时段时重新长出来，点一根看那一天）。
class HistorySummary extends StatelessWidget {
  const HistorySummary({super.key, required this.report});
  final ListeningReport report;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final stat = TextStyle(fontSize: 13, color: c.fg2);
    final strong = TextStyle(
      fontWeight: FontWeight.w600,
      color: c.fg,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final num = NumberFormat.decimalPattern(l10n.intlLocale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: report.listenedMs / 60000),
                duration: Motion.of(context, const Duration(milliseconds: 800)),
                curve: Curves.easeOutQuart,
                builder: (context, minutes, _) =>
                    _BigDuration(minutes: minutes.round()),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_delta(report) case final d?) _Delta(percent: d),
                  Text.rich(
                    _number(
                      l10n.historyTracksStat(report.tracks),
                      num.format(report.tracks),
                      strong,
                    ),
                    style: stat,
                  ),
                  Text.rich(
                    _number(
                      l10n.historyDaysStat(report.activeDays),
                      num.format(report.activeDays),
                      strong,
                    ),
                    style: stat,
                  ),
                  Text.rich(
                    _number(
                      l10n.historyArtistsStat(report.artists),
                      num.format(report.artists),
                      strong,
                    ),
                    style: stat,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _BarChart(key: ValueKey(report.range), report: report),
      ],
    );
  }

  /// 「108 首」里把数字加粗。
  static TextSpan _number(String text, String number, TextStyle strong) {
    final at = text.indexOf(number);
    if (at < 0) return TextSpan(text: text);
    return TextSpan(
      children: [
        TextSpan(text: text.substring(0, at)),
        TextSpan(text: number, style: strong),
        TextSpan(text: text.substring(at + number.length)),
      ],
    );
  }

  static int? _delta(ListeningReport r) {
    final prev = r.previousListenedMs;
    if (prev == null || prev <= 0) return null;
    return ((r.listenedMs - prev) / prev * 100).round();
  }
}

class _BigDuration extends StatelessWidget {
  const _BigDuration({required this.minutes});
  final int minutes;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    const big = TextStyle(
      fontSize: 44,
      height: 52 / 44,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.2,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final unit = TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w500,
      color: c.fg2,
      letterSpacing: 0,
    );
    final hours = minutes ~/ 60;
    final number = NumberFormat.decimalPattern(l10n.intlLocale);
    return Text.rich(
      TextSpan(
        style: big.copyWith(color: c.fg),
        children: [
          if (hours > 0) ...[
            TextSpan(text: number.format(hours)),
            TextSpan(text: ' ${l10n.historyHourUnit} ', style: unit),
            TextSpan(text: number.format(minutes % 60)),
            TextSpan(text: ' ${l10n.historyMinuteUnit}', style: unit),
          ] else ...[
            TextSpan(text: number.format(minutes)),
            TextSpan(text: ' ${l10n.historyMinutesUnit}', style: unit),
          ],
        ],
      ),
    );
  }
}

class _Delta extends StatelessWidget {
  const _Delta({required this.percent});
  final int percent;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final up = percent >= 0;
    final color = up
        ? (c.isDark ? const Color(0xFF4CD38A) : const Color(0xFF1F9D55))
        : (c.isDark ? const Color(0xFFFF7A6E) : const Color(0xFFD2483C));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        '${up ? '↑' : '↓'} ${percent.abs()}%',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _BarChart extends StatefulWidget {
  const _BarChart({super.key, required this.report});
  final ListeningReport report;

  @override
  State<_BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<_BarChart> {
  int? _tip;
  Timer? _hide;

  void _show(int i) {
    setState(() => _tip = i);
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _tip = null);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final r = widget.report;
    final bars = r.buckets;
    final max = bars.fold(1, (m, b) => b.listenedMs > m ? b.listenedMs : m);
    var hot = 0;
    for (var i = 0; i < bars.length; i++) {
      if (bars[i].listenedMs > bars[hot].listenedMs) hot = i;
    }
    final dense = bars.length > 12;
    final step = dense ? 5 : 1;
    return Container(
      height: 150,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(12, 28, 12, 8),
      decoration: BoxDecoration(
        color: c.isDark ? c.surface : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(20),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final gap = dense ? 3.0 : 6.0;
          final w = (box.maxWidth - gap * (bars.length - 1)) / bars.length;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (i, b) in bars.indexed) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _show(i),
                        child: Column(
                          children: [
                            Expanded(
                              child: _GrowBar(
                                fraction: b.listenedMs / max,
                                delay: Duration(
                                  milliseconds: i * (dense ? 12 : 40),
                                ),
                                color: i == bars.length - 1
                                    ? c.fg
                                    : i == hot
                                    ? c.fg2
                                    : c.surfaceHigh,
                                selected: _tip == i,
                              ),
                            ),
                            SizedBox(
                              height: 20,
                              child: (i % step == 0 || i == bars.length - 1)
                                  ? OverflowBox(
                                      maxWidth: 48,
                                      child: Align(
                                        alignment: Alignment.bottomCenter,
                                        child: Text(
                                          historyBucketLabel(
                                            context,
                                            r.range,
                                            b.start,
                                          ),
                                          maxLines: 1,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: i == bars.length - 1
                                                ? c.fg
                                                : c.fg3,
                                            fontWeight: i == bars.length - 1
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (_tip case final i?)
                Positioned(
                  left: (i * (w + gap) + w / 2 - 70).clamp(
                    -8,
                    box.maxWidth - 132,
                  ),
                  top: -24,
                  width: 140,
                  child: Center(
                    child: _Tip(
                      key: ValueKey(i),
                      text: historyBucketTip(context, r.range, bars[i]),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 一根柱子：首次出现时从底部按错开的延迟弹起来。
class _GrowBar extends StatefulWidget {
  const _GrowBar({
    required this.fraction,
    required this.delay,
    required this.color,
    required this.selected,
  });
  final double fraction;
  final Duration delay;
  final Color color;
  final bool selected;

  @override
  State<_GrowBar> createState() => _GrowBarState();
}

class _GrowBarState extends State<_GrowBar>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  late final _t = CurvedAnimation(parent: _c, curve: Motion.spring);
  Timer? _start;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status != AnimationStatus.dismissed || _start != null) return;
    if (Motion.reduced(context)) {
      _c.value = 1;
    } else {
      _start = Timer(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _start?.cancel();
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    builder: (context, _) => Align(
      alignment: Alignment.bottomCenter,
      child: FractionallySizedBox(
        heightFactor:
            (widget.fraction <= 0
                ? .015
                : (widget.fraction * .96).clamp(.04, 1.0)) *
            _t.value.clamp(0.0, 1.2),
        widthFactor: 1,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          decoration: BoxDecoration(
            color: widget.selected
                ? Color.lerp(widget.color, EchoColors.of(context).fg, .5)
                : widget.color,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );
}

class _Tip extends StatelessWidget {
  const _Tip({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, Motion.medium),
      curve: Motion.springOf(context),
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 6 * (1 - t)),
          child: child,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: c.fg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(fontSize: 11, color: c.bg),
        ),
      ),
    );
  }
}
