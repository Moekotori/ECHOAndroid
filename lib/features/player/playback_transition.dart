import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'player_controller.dart';

/// 播放过渡三选一：无缝播放、淡入淡出、智能过渡。
/// 播放设置和播放队列共用这一份设置。
enum PlaybackTransition {
  gapless,
  fade,
  smart;

  static PlaybackTransition of(SettingsController s) =>
      s.flag('smartTransition')
      ? smart
      : s.flag('trackFade')
      ? fade
      : gapless;

  String label(AppLocalizations l10n) => switch (this) {
    gapless => l10n.gaplessPlayback,
    fade => l10n.transitionFadeShort,
    smart => l10n.transitionSmartShort,
  };

  void apply(SettingsController s) =>
      s.setAll({'trackFade': this == fade, 'smartTransition': this == smart});

  PlaybackTransition get next =>
      PlaybackTransition.values[(index + 1) % PlaybackTransition.values.length];

  /// 当前输出下这种过渡不起作用：淡入淡出在关闭音效时失效，智能过渡在 USB 独占时失效。
  bool inactiveFor(PlayerController player, SettingsController s) =>
      switch (this) {
        gapless => false,
        fade => outputEffectsOff(player, s),
        smart => outputIsExclusive(player, s),
      };
}

bool outputIsExclusive(PlayerController player, SettingsController s) =>
    player.isNative ? player.exclusive : s.flag('usbExclusive');

/// 原生播放锁定速度（独占且位完美）时，淡入淡出这类音效不生效。
bool outputEffectsOff(PlayerController player, SettingsController s) =>
    player.isNative
    ? player.nativeState.speedLocked
    : outputIsExclusive(player, s) && s.flag('bitPerfect');
