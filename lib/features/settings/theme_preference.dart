import 'package:material_ui/material_ui.dart';

import 'settings_controller.dart';

/// 一天里的某个时刻，按分钟计，存档格式为 `HH:mm`。
@immutable
class DayTime {
  const DayTime(this.minutes) : assert(minutes >= 0 && minutes < 24 * 60);

  /// 读不懂的存档回到 [fallback]。
  static DayTime parse(String text, DayTime fallback) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text.trim());
    if (match == null) return fallback;
    final h = int.parse(match[1]!), m = int.parse(match[2]!);
    if (h > 23 || m > 59) return fallback;
    return DayTime(h * 60 + m);
  }

  final int minutes;
  int get hour => minutes ~/ 60;
  int get minute => minutes % 60;

  @override
  String toString() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is DayTime && other.minutes == minutes;

  @override
  int get hashCode => minutes.hashCode;
}

/// 定时深色：从 [darkFrom] 起用深色，到 [lightFrom] 换回浅色，可以跨过午夜。
@immutable
class ThemeSchedule {
  const ThemeSchedule({required this.darkFrom, required this.lightFrom});

  static const defaultDarkFrom = DayTime(22 * 60);
  static const defaultLightFrom = DayTime(7 * 60);

  factory ThemeSchedule.of(SettingsController s) => ThemeSchedule(
    darkFrom: DayTime.parse(s.text('darkStart'), defaultDarkFrom),
    lightFrom: DayTime.parse(s.text('darkEnd'), defaultLightFrom),
  );

  final DayTime darkFrom, lightFrom;

  /// 两个时刻相同时没有可切换的区间，视为一直浅色。
  bool get empty => darkFrom == lightFrom;

  /// 深色区间的分钟数。
  int get darkMinutes => (lightFrom.minutes - darkFrom.minutes) % (24 * 60);

  bool darkAt(DateTime time) {
    if (empty) return false;
    final now = time.hour * 60 + time.minute;
    final a = darkFrom.minutes, b = lightFrom.minutes;
    return a < b ? now >= a && now < b : now >= a || now < b;
  }

  /// [time] 之后最近一次切换的时刻。按日历日推算，夏令时当天也落在墙上时间。
  DateTime nextChange(DateTime time) {
    if (empty) return DateTime(time.year, time.month, time.day + 1);
    final target = darkAt(time) ? lightFrom : darkFrom;
    var at = DateTime(
      time.year,
      time.month,
      time.day,
      target.hour,
      target.minute,
    );
    if (!at.isAfter(time)) {
      at = DateTime(
        time.year,
        time.month,
        time.day + 1,
        target.hour,
        target.minute,
      );
    }
    return at;
  }
}

/// 外观页的明暗选项。存档值沿用早期版本写下的中文，换语言不影响已存的选择。
///
/// 这里只管「明还是暗」；以后加配色方案（例如纯黑、暖色纸页）另起一个设置维度，
/// 在 EchoApp 装配成浅色、深色两套 [ThemeData]，这里和定时规则不用改。
enum ThemeChoice {
  system('跟随系统', ThemeMode.system),
  light('浅色', ThemeMode.light),
  dark('深色', ThemeMode.dark);

  const ThemeChoice(this.stored, this.mode);

  /// 写进 `theme` 的值。
  final String stored;
  final ThemeMode mode;

  static const key = 'theme';

  static ThemeChoice parse(String stored) => values.firstWhere(
    (c) => c.stored == stored,
    orElse: () => ThemeChoice.system,
  );

  static ThemeChoice of(SettingsController s) => parse(s.text(key));
}

/// 按设置和当前时间算出应用的明暗。打开定时后，[ThemeChoice] 暂不生效。
ThemeMode resolveThemeMode(SettingsController s, DateTime now) {
  if (s.flag('scheduledDark')) {
    return ThemeSchedule.of(s).darkAt(now) ? ThemeMode.dark : ThemeMode.light;
  }
  return ThemeChoice.of(s).mode;
}
