import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/time_wheel_sheet.dart';
import '../../l10n/localization.dart';
import 'settings_controller.dart';
import 'theme_preference.dart';

const _dayColor = Color(0xFFF4F1EA);
const _nightColor = Color(0xFF17171C);

/// 定时深色：一条 24 小时时间轴标出深色区间和此刻，下面两个时刻点开用滚轮改。
class ThemeScheduleView extends StatefulWidget {
  const ThemeScheduleView({super.key, this.now});

  /// 测试时固定当前时间。
  final DateTime Function()? now;

  @override
  State<ThemeScheduleView> createState() => _ThemeScheduleViewState();
}

class _ThemeScheduleViewState extends State<ThemeScheduleView> {
  Timer? _tick;
  late DateTime _now = _read();

  DateTime _read() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  /// 对齐到下一分钟整点再刷新，此刻标记和「现在是…」都按分钟走。
  void _schedule() {
    final now = _read();
    _tick = Timer(
      Duration(seconds: 60 - now.second, milliseconds: -now.millisecond),
      () {
        if (!mounted) return;
        setState(() => _now = _read());
        _schedule();
      },
    );
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _pick(String key, String title, DayTime current) async {
    final picked = await showTimeWheelSheet(
      context,
      title: title,
      initial: (hour: current.hour, minute: current.minute),
      confirm: context.l10n.done,
    );
    if (picked == null || !mounted) return;
    SettingsScope.read(
      context,
    ).set(key, DayTime(picked.hour * 60 + picked.minute).toString());
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final schedule = ThemeSchedule.of(s);
    final nextDay = schedule.lightFrom.minutes <= schedule.darkFrom.minutes;
    final dark = schedule.darkAt(_now);
    final status = schedule.empty
        ? l10n.themeScheduleEmpty
        : dark
        ? l10n.themeNowDarkUntil(schedule.lightFrom.toString())
        : l10n.themeNowLightUntil(schedule.darkFrom.toString());
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 40,
            child: _AnimatedDayBar(
              schedule: schedule,
              now: _now,
              duration: Motion.of(context, Motion.medium),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 14,
            child: Stack(
              children: [
                for (final hour in const [0, 6, 12, 18, 24])
                  Align(
                    alignment: Alignment(hour / 12 - 1, 0),
                    child: Text(
                      '$hour',
                      style: TextStyle(
                        fontSize: 11,
                        height: 14 / 11,
                        color: c.fg3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _TimeTile(
                  icon: Icons.dark_mode_rounded,
                  label: l10n.themeDarkFrom,
                  time: schedule.darkFrom,
                  onTap: () =>
                      _pick('darkStart', l10n.themeDarkFrom, schedule.darkFrom),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _TimeTile(
                  icon: Icons.light_mode_rounded,
                  label: l10n.themeLightFrom,
                  time: schedule.lightFrom,
                  suffix: nextDay && !schedule.empty ? l10n.themeNextDay : null,
                  onTap: () =>
                      _pick('darkEnd', l10n.themeLightFrom, schedule.lightFrom),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: Text(
              status,
              key: ValueKey(status),
              style: TextStyle(fontSize: 13, height: 18 / 13, color: c.fg2),
            ),
          ),
        ],
      ),
    );
  }
}

/// 两端时刻变化时插值，让深色区间滑到新位置。
class _AnimatedDayBar extends ImplicitlyAnimatedWidget {
  const _AnimatedDayBar({
    required this.schedule,
    required this.now,
    required super.duration,
  }) : super(curve: Motion.emphasized);

  final ThemeSchedule schedule;
  final DateTime now;

  @override
  AnimatedWidgetBaseState<_AnimatedDayBar> createState() => _DayBarState();
}

class _DayBarState extends AnimatedWidgetBaseState<_AnimatedDayBar> {
  Tween<double>? _start, _length;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    final s = widget.schedule;
    _start =
        visitor(
              _start,
              s.darkFrom.minutes.toDouble(),
              (v) => _WrapTween(begin: v as double),
            )
            as Tween<double>?;
    _length =
        visitor(
              _length,
              s.empty ? 0.0 : s.darkMinutes.toDouble(),
              (v) => Tween<double>(begin: v as double),
            )
            as Tween<double>?;
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return CustomPaint(
      painter: _DayBarPainter(
        start: _start!.evaluate(animation),
        length: _length!.evaluate(animation),
        now: widget.now.hour * 60 + widget.now.minute + widget.now.second / 60,
        hair: c.hair,
        textDirection: Directionality.of(context),
      ),
    );
  }
}

/// 沿一天的环走最短路，23:00 改到 01:00 时往后滑两小时，而不是倒退一整天。
class _WrapTween extends Tween<double> {
  _WrapTween({super.begin});

  @override
  double lerp(double t) {
    final a = begin!, b = end!;
    const day = 24 * 60.0;
    final diff = ((b - a + day * 1.5) % day) - day / 2;
    return (a + diff * t) % day;
  }
}

class _DayBarPainter extends CustomPainter {
  _DayBarPainter({
    required this.start,
    required this.length,
    required this.now,
    required this.hair,
    required this.textDirection,
  });

  final double start, length, now;
  final Color hair;
  final TextDirection textDirection;

  static const _day = 24 * 60.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final bar = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(12),
    );
    double x(double minutes) => minutes / _day * w;

    canvas.save();
    canvas.clipRRect(bar);
    canvas.drawRect(Offset.zero & size, Paint()..color = _dayColor);

    // 深色区间可能跨过午夜，拆成最多两段。
    final end = start + length;
    final night = <(double, double)>[
      if (end <= _day) (start, end) else ...[(start, _day), (0, end - _day)],
    ];
    final nightPaint = Paint()..color = _nightColor;
    for (final (a, b) in night) {
      canvas.drawRect(Rect.fromLTRB(x(a), 0, x(b), h), nightPaint);
    }
    // 白天也可能被拆成两段：取总的补集。
    final day = <(double, double)>[];
    var cursor = 0.0;
    for (final (a, b) in [...night]..sort((p, q) => p.$1.compareTo(q.$1))) {
      if (a > cursor) day.add((cursor, a));
      cursor = math.max(cursor, b);
    }
    if (cursor < _day) day.add((cursor, _day));

    _icon(
      canvas,
      Icons.dark_mode_rounded,
      night,
      x,
      h,
      const Color(0xCCFFFFFF),
    );
    _icon(canvas, Icons.light_mode_rounded, day, x, h, const Color(0xFF9A8F78));
    canvas.restore();

    canvas.drawRRect(
      bar,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = hair,
    );

    // 此刻：一根白色细柱，深浅两段上都看得清。
    final nx = x(now).clamp(3.0, w - 3.0);
    final marker = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(nx, h / 2), width: 4, height: h + 8),
      const Radius.circular(2),
    );
    canvas.drawRRect(
      marker.shift(const Offset(0, 1)),
      Paint()
        ..color = const Color(0x55000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawRRect(marker, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRRect(
      marker,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .5
        ..color = const Color(0x33000000),
    );
  }

  /// 图标画在最宽那一段的中间，放不下就不画。
  void _icon(
    Canvas canvas,
    IconData icon,
    List<(double, double)> spans,
    double Function(double) x,
    double h,
    Color color,
  ) {
    if (spans.isEmpty) return;
    final (a, b) = spans.reduce((p, q) => q.$2 - q.$1 > p.$2 - p.$1 ? q : p);
    final width = x(b) - x(a);
    if (width < 30) return;
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 16,
          color: color,
        ),
      ),
      textDirection: textDirection,
    )..layout();
    painter.paint(
      canvas,
      Offset((x(a) + x(b) - painter.width) / 2, (h - painter.height) / 2),
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_DayBarPainter old) =>
      old.start != start ||
      old.length != length ||
      old.now != now ||
      old.hair != hair;
}

class _TimeTile extends StatelessWidget {
  const _TimeTile({
    required this.icon,
    required this.label,
    required this.time,
    required this.onTap,
    this.suffix,
  });

  final IconData icon;
  final String label;
  final DayTime time;
  final String? suffix;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      semanticLabel: '$label $time',
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: c.fg.withValues(alpha: .05),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: c.fg2),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      color: c.fg2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // 窄屏或大字号下整行缩小，不折行。
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '$time',
                    style: TextStyle(
                      fontSize: 24,
                      height: 30 / 24,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (suffix case final suffix?) ...[
                    const SizedBox(width: 6),
                    Text(suffix, style: TextStyle(fontSize: 12, color: c.fg3)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
