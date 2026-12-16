import 'package:echo_mobile/app/theme_clock.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/theme_preference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const night = ThemeSchedule(
    darkFrom: DayTime(22 * 60),
    lightFrom: DayTime(7 * 60),
  );
  const nap = ThemeSchedule(
    darkFrom: DayTime(13 * 60),
    lightFrom: DayTime(14 * 60 + 30),
  );

  test('解析存档时刻，读不懂时回到默认', () {
    const fallback = DayTime(5);
    expect(DayTime.parse('07:30', fallback).minutes, 450);
    expect(DayTime.parse('7:05', fallback).toString(), '07:05');
    expect(DayTime.parse('24:00', fallback), fallback);
    expect(DayTime.parse('晚上', fallback), fallback);
  });

  test('跨午夜的深色区间', () {
    expect(night.darkAt(DateTime(2026, 12, 1, 21, 59)), isFalse);
    expect(night.darkAt(DateTime(2026, 12, 1, 22)), isTrue);
    expect(night.darkAt(DateTime(2026, 12, 2, 3)), isTrue);
    expect(night.darkAt(DateTime(2026, 12, 2, 7)), isFalse);
    expect(night.darkMinutes, 9 * 60);
  });

  test('不跨午夜的深色区间', () {
    expect(nap.darkAt(DateTime(2026, 12, 1, 12, 59)), isFalse);
    expect(nap.darkAt(DateTime(2026, 12, 1, 14, 29)), isTrue);
    expect(nap.darkAt(DateTime(2026, 12, 1, 14, 30)), isFalse);
  });

  test('下一次切换时刻', () {
    expect(
      night.nextChange(DateTime(2026, 12, 1, 12)),
      DateTime(2026, 12, 1, 22),
    );
    expect(
      night.nextChange(DateTime(2026, 12, 1, 23)),
      DateTime(2026, 12, 2, 7),
    );
    expect(
      night.nextChange(DateTime(2026, 12, 2, 1)),
      DateTime(2026, 12, 2, 7),
    );
    expect(
      night.nextChange(DateTime(2026, 12, 31, 22)),
      DateTime(2027, 1, 1, 7),
    );
  });

  test('起止相同视为不切换', () {
    const same = ThemeSchedule(darkFrom: DayTime(60), lightFrom: DayTime(60));
    expect(same.empty, isTrue);
    expect(same.darkAt(DateTime(2026, 12, 1, 1)), isFalse);
  });

  test('定时打开时覆盖主题选项', () {
    final s = SettingsController(initial: {'theme': '深色'});
    final noon = DateTime(2026, 12, 1, 12);
    expect(resolveThemeMode(s, noon), ThemeMode.dark);
    s.set('scheduledDark', true);
    expect(resolveThemeMode(s, noon), ThemeMode.light);
    expect(resolveThemeMode(s, DateTime(2026, 12, 1, 23)), ThemeMode.dark);
  });

  testWidgets('ThemeClock 到点切换并通知', (tester) async {
    var now = DateTime(2026, 12, 1, 21, 59, 30);
    final s = SettingsController(initial: {'scheduledDark': true});
    final clock = ThemeClock(s, now: () => now);
    addTearDown(clock.dispose);
    var notified = 0;
    clock.addListener(() => notified++);
    expect(clock.mode, ThemeMode.light);

    now = DateTime(2026, 12, 1, 22, 0, 1);
    await tester.pump(const Duration(seconds: 31));
    expect(clock.mode, ThemeMode.dark);
    expect(notified, 1);

    s.set('scheduledDark', false);
    expect(clock.mode, ThemeMode.system);
    expect(notified, 2);
  });
}
