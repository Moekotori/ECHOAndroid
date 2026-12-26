import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../features/settings/settings_controller.dart';

/// 页面在用户操作时读取当前偏好，切换设置不需要重建所有按钮。
/// 没有设置作用域的独立控件沿用按键反馈，切歌振动始终需要用户主动开启。
abstract final class EchoHaptics {
  static SettingsController? _settings(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsScope>()?.notifier;

  static bool _enabled(BuildContext context) =>
      context.mounted && (_settings(context)?.flag('haptics') ?? true);

  static void selectionClick(BuildContext context) {
    if (_enabled(context)) HapticFeedback.selectionClick();
  }

  static void lightImpact(BuildContext context) {
    if (_enabled(context)) HapticFeedback.lightImpact();
  }

  static void mediumImpact(BuildContext context) {
    if (_enabled(context)) HapticFeedback.mediumImpact();
  }

  static void trackSwipe(BuildContext context) {
    if (!context.mounted) return;
    final settings = _settings(context);
    if (settings != null &&
        settings.flag('haptics') &&
        settings.flag('swipeTrackHaptics')) {
      HapticFeedback.mediumImpact();
    }
  }
}
