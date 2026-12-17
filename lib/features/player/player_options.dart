import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../connect/hub/cast_outputs.dart';
import '../duo/duo_session.dart';
import 'player_controller.dart';
import '../../l10n/localization.dart';

/// 可以投送到的设备。本机是第一个目标。
@immutable
class CastTarget {
  const CastTarget({
    required this.id,
    required this.name,
    required this.detail,
    required this.icon,
    this.output = '',
    this.available = true,
    this.needsPairing = false,
  });

  final String id, name, detail, output;
  final IconData icon;
  final bool available, needsPairing;

  bool get isLocal => id == local.id;

  String displayName(AppLocalizations l10n) => isLocal ? l10n.thisPhone : name;
  String displayDetail(AppLocalizations l10n) =>
      isLocal ? l10n.localOutput : detail;

  static const local = CastTarget(
    id: 'local',
    name: '',
    detail: '',
    icon: Icons.smartphone_rounded,
  );
}

/// 投送目标由外壳持有，Android 的睡眠定时由原生播放服务负责。
class PlayerOptions extends ChangeNotifier {
  PlayerOptions({
    required this.player,
    required this.targets,
    this.lanCast,
    this.duo,
  }) : _target = targets.first,
       _sleep = player.nativeState.sleepTimerMinutes {
    if (player.isNative) player.addListener(_syncNativeSleep);
  }

  final PlayerController player;
  final List<CastTarget> targets;

  /// 局域网 DLNA / Chromecast 输出；只有 Android 原生播放器提供。
  final CastOutputs? lanCast;
  final DuoSession? duo;

  CastTarget _target;
  CastTarget get target => _target;
  set target(CastTarget t) {
    if (t.id == _target.id) return;
    _target = t;
    notifyListeners();
  }

  /// 0 为关闭，-1 为「本曲结束」，其余为分钟。
  int get sleep => _sleep;
  int _sleep;
  Timer? _sleepTimer;
  String? _sleepTrack;

  set sleep(int minutes) {
    if (player.isNative) {
      player.setSleepTimer(minutes);
      return;
    }
    _sleepTimer?.cancel();
    _sleepTimer = null;
    player.removeListener(_watchTrackEnd);
    _sleep = minutes;
    if (minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), _fallAsleep);
    } else if (minutes < 0) {
      _sleepTrack = player.track?.id;
      player.addListener(_watchTrackEnd);
    }
    notifyListeners();
  }

  void _syncNativeSleep() {
    final minutes = player.nativeState.sleepTimerMinutes;
    if (_sleep == minutes) return;
    _sleep = minutes;
    notifyListeners();
  }

  /// 样例模式下换到下一首时暂停。
  void _watchTrackEnd() {
    if (player.track?.id != _sleepTrack) _fallAsleep();
  }

  void _fallAsleep() {
    if (player.playing) player.toggle();
    sleep = 0;
  }

  @override
  void dispose() {
    player.removeListener(_syncNativeSleep);
    _sleepTimer?.cancel();
    player.removeListener(_watchTrackEnd);
    super.dispose();
  }
}

/// Settings inside the app shell read the same output target as the player.
class PlayerOptionsScope extends InheritedNotifier<PlayerOptions> {
  const PlayerOptionsScope({
    super.key,
    required PlayerOptions options,
    required super.child,
  }) : super(notifier: options);

  static PlayerOptions? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PlayerOptionsScope>()
      ?.notifier;
}
