import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../features/settings/settings_controller.dart';
import '../features/settings/theme_preference.dart';

/// 应用当前该用的明暗。设置改动、定时到点、回到前台时重新计算。
///
/// 后台时系统可能推迟计时器，所以回到前台总会按墙上时间校准一次。
class ThemeClock extends ChangeNotifier with WidgetsBindingObserver {
  ThemeClock(this._settings, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    _mode = resolveThemeMode(_settings, _now());
    _settings.addListener(_refresh);
    WidgetsBinding.instance.addObserver(this);
    _arm();
  }

  final SettingsController _settings;
  final DateTime Function() _now;
  late ThemeMode _mode;
  Timer? _timer;

  ThemeMode get mode => _mode;

  void _refresh() {
    final next = resolveThemeMode(_settings, _now());
    _arm();
    if (next == _mode) return;
    _mode = next;
    notifyListeners();
  }

  void _arm() {
    _timer?.cancel();
    _timer = null;
    if (!_settings.flag('scheduledDark')) return;
    final now = _now();
    // 多等一秒，避免计时器略早触发时还落在旧区间里。
    final wait =
        ThemeSchedule.of(_settings).nextChange(now).difference(now) +
        const Duration(seconds: 1);
    _timer = Timer(wait, _refresh);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _settings.removeListener(_refresh);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
