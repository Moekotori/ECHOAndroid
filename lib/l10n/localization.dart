import 'package:material_ui/material_ui.dart';

import 'generated/app_localizations.dart';

export 'generated/app_localizations.dart' show AppLocalizations;

const systemLanguage = 'system';
const _traditionalChinese = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hant',
);
const _traditionalChineseRegions = {'HK', 'MO', 'TW'};

const appLocalizationDelegates = [
  AppLocalizations.delegate,
  ...GlobalMaterialLocalizations.delegates,
];

final _systemFallback = lookupAppLocalizations(
  AppLocalizations.supportedLocales.first,
);

extension EchoLocalization on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this) ?? _systemFallback;
}

extension EchoLocalizedFormatting on AppLocalizations {
  // ECHO PC 读取无艺人标签的音频时写入这个占位值。只在显示时替换。
  String pcArtist(String value) =>
      value == 'Unknown Artist' ? unknownArtist : value;

  // intl stores the Traditional Chinese date and number data under zh_TW.
  String get intlLocale => localeName == 'zh_Hant' ? 'zh_TW' : localeName;

  String formatMinutes(int minutes) {
    if (minutes < 60) return durationMinutes(minutes);
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    return remainder == 0
        ? durationHours(hours)
        : durationHoursMinutes(hours, remainder);
  }
}

/// 桌面组件没有 BuildContext，语言选择与应用内的 MaterialApp 保持一致。
AppLocalizations appStrings(String language) => lookupAppLocalizations(
  appLocale(language) ??
      resolveAppLocale(
        WidgetsBinding.instance.platformDispatcher.locales,
        AppLocalizations.supportedLocales,
      ),
);

Locale? appLocale(String language) {
  for (final locale in AppLocalizations.supportedLocales) {
    if (locale.toLanguageTag() == language) return locale;
  }
  return null;
}

Locale resolveAppLocale(List<Locale>? preferred, Iterable<Locale> supported) =>
    basicLocaleListResolution(
      preferred?.map(_withChineseScript).toList(),
      supported,
    );

Locale _withChineseScript(Locale locale) {
  if (locale.languageCode != 'zh') return locale;
  if (locale.scriptCode == 'Hans') return const Locale('zh');
  // Some platforms report the region without the BCP 47 script subtag.
  if (locale.scriptCode == null &&
      _traditionalChineseRegions.contains(locale.countryCode)) {
    return _traditionalChinese;
  }
  return locale;
}

String normalizeAppLanguage(String value) {
  final tag = switch (value.trim().replaceAll('_', '-').toLowerCase()) {
    '简体中文' => 'zh',
    '繁體中文' => 'zh-hant',
    'english' => 'en',
    '日本語' || 'japanese' => 'ja',
    final tag => tag,
  };
  final parts = _languageTag.firstMatch(tag);
  if (parts == null) return systemLanguage;
  final language = parts[1]!;
  final script = parts[2];
  final locale = Locale.fromSubtags(
    languageCode: language,
    scriptCode: script == null
        ? null
        : '${script[0].toUpperCase()}${script.substring(1)}',
    countryCode: parts[3]?.toUpperCase(),
  );
  final supported = AppLocalizations.supportedLocales.where(
    (locale) => locale.languageCode == language,
  );
  if (supported.isEmpty) return systemLanguage;
  return resolveAppLocale([locale], supported).toLanguageTag();
}

final _languageTag = RegExp(
  r'^([a-z]{2,8})(?:-([a-z]{4}))?(?:-([a-z]{2}|[0-9]{3}))?$',
);

String appLanguageLabel(AppLocalizations l10n, String language) {
  final locale = appLocale(language);
  return locale == null
      ? l10n.followSystem
      : lookupAppLocalizations(locale).languageName;
}
