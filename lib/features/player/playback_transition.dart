import 'package:echo_platform/echo_platform.dart' show LocalAudioOutput;

import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'player_controller.dart';

/// 主要的衔接方式。智能过渡还可用淡化时长限制重叠并在混音不可用时回退。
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

  String summary(
    AppLocalizations l10n,
    SettingsController s, {
    bool onlySmartInactive = false,
  }) {
    if (!s.flag('trackFade')) return label(l10n);
    final duration = l10n.fadeSeconds(s.number('trackFadeSeconds'));
    if (this == fade) return '${label(l10n)} · $duration';
    final smartLabel = onlySmartInactive
        ? '${label(l10n)} (${l10n.inactive})'
        : label(l10n);
    return '$smartLabel · ${l10n.transitionFadeDuration(duration)}';
  }

  void apply(SettingsController s) {
    if (this == of(s)) return;
    s.setAll({
      'smartTransition': this == smart,
      'trackFade': this == fade || this == smart && s.flag('trackFade'),
    });
  }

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

String? transitionRestriction(
  AppLocalizations l10n,
  PlayerController player,
  SettingsController s, {
  bool includePlayPause = false,
}) {
  final smart = s.flag('smartTransition') && outputIsExclusive(player, s);
  final fade =
      (s.flag('trackFade') || includePlayPause && s.flag('playPauseFade')) &&
      outputEffectsOff(player, s);
  if (!fade) return smart ? l10n.transitionUsbLimit : null;
  final direct = player.isNative
      ? player.audioOutput == LocalAudioOutput.bitPerfect
      : s.flag('bitPerfect');
  if (direct) {
    return smart ? l10n.transitionBothLimit : l10n.transitionDirectLimit;
  }
  return [
    if (smart) l10n.transitionUsbLimit,
    l10n.transitionLockedLimit,
  ].join(' · ');
}
