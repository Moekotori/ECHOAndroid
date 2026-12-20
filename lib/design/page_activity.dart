import 'package:flutter/widgets.dart';

/// 路由或标签隐藏、应用失去前台时，停止页面自己的定时器和读取。
/// 首次可见及重新露出时通知一次。播放服务、传输会话不受影响。
mixin PageActivity<T extends StatefulWidget> on State<T> {
  AppLifecycleListener? _activityListener;
  bool _tickerEnabled = false;
  bool _pageActive = false;

  bool get pageActive => _pageActive;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _activityListener ??= AppLifecycleListener(onStateChange: _updateActivity);
    _updateActivity(WidgetsBinding.instance.lifecycleState);
  }

  void _updateActivity(AppLifecycleState? state) {
    final next =
        _tickerEnabled && (state == null || state == AppLifecycleState.resumed);
    if (_pageActive == next) return;
    _pageActive = next;
    onPageActivityChanged(next);
  }

  void onPageActivityChanged(bool active);

  @override
  void dispose() {
    _activityListener?.dispose();
    super.dispose();
  }
}
