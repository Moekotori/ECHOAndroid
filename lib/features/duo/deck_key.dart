import 'package:flutter/services.dart';

/// The same bindings are used by the native channel and the FlutterView probe.
/// This stage observes actions, but never calls the player.
enum DeckKey {
  up('↑', '上移一行', LogicalKeyboardKey.arrowUp),
  down('↓', '下移一行', LogicalKeyboardKey.arrowDown),
  left('←', '后退 5 秒', LogicalKeyboardKey.arrowLeft),
  right('→', '前进 5 秒', LogicalKeyboardKey.arrowRight),
  a('A', '确认选曲', LogicalKeyboardKey.gameButtonA),
  b('B', '取消 / 返回当前项', LogicalKeyboardKey.gameButtonB),
  x('X', '播放 / 暂停', LogicalKeyboardKey.gameButtonX),
  y('Y', '曲库开关', LogicalKeyboardKey.gameButtonY),
  l1('L1', '上一首', LogicalKeyboardKey.gameButtonLeft1),
  r1('R1', '下一首', LogicalKeyboardKey.gameButtonRight1),
  l2('L2', '下个播放模式', LogicalKeyboardKey.gameButtonLeft2);

  const DeckKey(this.label, this.action, this.logical);
  final String label;
  final String action;
  final LogicalKeyboardKey logical;

  bool get canRepeat => switch (this) {
    up || down || left || right => true,
    _ => false,
  };

  String get code => canRepeat ? name : label;

  static final byCode = {for (final key in values) key.code: key};
  static final byLogical = {
    for (final key in values) key.logical: key,
    LogicalKeyboardKey.select: a,
  };
}

class InputTally {
  final presses = <DeckKey, int>{};
  final held = <DeckKey>{};
  DeckKey? last;
  int repeats = 0;
  int actions = 0;

  String accept(DeckKey key, String phase) {
    if (phase == 'up') return held.remove(key) ? 'up' : 'orphan';
    if (phase == 'repeat') {
      if (!held.contains(key)) return 'orphan';
      if (!key.canRepeat) return 'ignored';
      repeats++;
    } else if (phase == 'down') {
      if (!held.add(key)) return 'duplicate';
      presses[key] = (presses[key] ?? 0) + 1;
      repeats = 0;
    } else {
      return 'invalid';
    }
    last = key;
    actions++;
    return key.code;
  }
}
