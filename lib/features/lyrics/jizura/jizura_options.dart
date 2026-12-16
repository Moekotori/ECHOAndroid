import '../../../l10n/localization.dart';
import '../../settings/settings_controller.dart';

/// 「设置 → 歌词 → Afterglow」的各项：键名、默认值、交给宿主页的形状和选项文字。
///
/// 除画质外都参与「这一版」的种子：改了设置，同一首歌换成按新设置组合的画面。
abstract final class JizuraOptions {
  static const theme = 'jizuraTheme';
  static const tone = 'jizuraTone';
  static const extra = 'jizuraExtra';
  static const wa = 'jizuraWa';
  static const horror = 'jizuraHorror';
  static const calm = 'jizuraCalm';
  static const hud = 'jizuraHud';
  static const perSong = 'jizuraPerSong';
  static const quality = 'jizuraQuality';

  /// 「每首歌换新画面」关闭时，全部歌曲共用的第几版。
  static const roll = 'jizuraRoll';

  static const defaults = <String, Object>{
    theme: 'auto',
    tone: 'auto',
    extra: true,
    wa: true,
    horror: false,
    calm: false,
    hud: 'auto',
    perSong: true,
    quality: 'auto',
    roll: 0.0,
  };

  /// JIZURA 的「テーマ」，auto 为不限。
  static const themes = [
    'auto',
    'lyricpv',
    'kinetic',
    'ballad',
    'pop',
    'wa',
    'horror',
  ];
  static const tones = ['auto', 'dark', 'light'];
  static const huds = ['auto', 'on', 'off'];
  static const qualities = ['auto', 'saver', 'sharp'];

  /// 交给宿主页 `echo.load` 的 options。
  static Map<String, Object> of(SettingsController s) => {
    'theme': s.text(theme),
    'tone': s.text(tone),
    'extra': s.flag(extra),
    'wa': s.flag(wa),
    'horror': s.flag(horror),
    'calm': s.flag(calm),
    'hud': s.text(hud),
    'quality': s.text(quality),
  };

  static String? themeDetail(AppLocalizations l10n, String id) => switch (id) {
    'auto' => l10n.jizuraThemeAutoDetail,
    'lyricpv' => l10n.jizuraThemeLyricpvDetail,
    'kinetic' => l10n.jizuraThemeKineticDetail,
    'ballad' => l10n.jizuraThemeBalladDetail,
    'pop' => l10n.jizuraThemePopDetail,
    'wa' => l10n.jizuraThemeWaDetail,
    'horror' => l10n.jizuraThemeHorrorDetail,
    _ => null,
  };

  /// 选项显示文字，由 `settingValueLabel` 转来。
  static String label(AppLocalizations l10n, String key, String value) =>
      switch ((key, value)) {
        (theme, 'lyricpv') => l10n.jizuraThemeLyricpv,
        (theme, 'kinetic') => l10n.jizuraThemeKinetic,
        (theme, 'ballad') => l10n.jizuraThemeBallad,
        (theme, 'pop') => l10n.jizuraThemePop,
        (theme, 'wa') => l10n.jizuraThemeWa,
        (theme, 'horror') => l10n.jizuraThemeHorror,
        (theme || tone, 'auto') => l10n.jizuraRandom,
        (tone, 'dark') => l10n.jizuraToneDark,
        (tone, 'light') => l10n.jizuraToneLight,
        (hud || quality, 'auto') => l10n.jizuraAuto,
        (hud, 'on') => l10n.jizuraHudOn,
        (hud, 'off') => l10n.jizuraHudOff,
        (quality, 'saver') => l10n.jizuraQualitySaver,
        (quality, 'sharp') => l10n.jizuraQualitySharp,
        _ => value,
      };
}
