import '../../l10n/localization.dart';

/// 发现电台里的一个入口：按电台目录的分类标签或两位国家代码筛选，都为空时是全球热门。
class RadioCategory {
  const RadioCategory(this.label, {this.tag = '', this.countryCode = ''});

  final String Function(AppLocalizations l10n) label;
  final String tag;
  final String countryCode;
}

/// 按类型浏览，第一格是全球热门。
final radioGenreCategories = [
  RadioCategory((l) => l.radioTop),
  RadioCategory((l) => l.radioNews, tag: 'news'),
  RadioCategory((l) => l.radioPop, tag: 'pop'),
  RadioCategory((l) => l.radioRock, tag: 'rock'),
  RadioCategory((l) => l.radioJazz, tag: 'jazz'),
  RadioCategory((l) => l.radioClassical, tag: 'classical'),
  RadioCategory((l) => l.radioElectronic, tag: 'electronic'),
  RadioCategory((l) => l.radioLofi, tag: 'lofi'),
];

/// 按地区浏览。
final radioRegionCategories = [
  RadioCategory((l) => l.regionMainland, countryCode: 'CN'),
  RadioCategory((l) => l.regionHongKong, countryCode: 'HK'),
  RadioCategory((l) => l.regionTaiwan, countryCode: 'TW'),
  RadioCategory((l) => l.regionJapan, countryCode: 'JP'),
  RadioCategory((l) => l.regionKorea, countryCode: 'KR'),
  RadioCategory((l) => l.regionUs, countryCode: 'US'),
  RadioCategory((l) => l.regionUk, countryCode: 'GB'),
  RadioCategory((l) => l.regionFrance, countryCode: 'FR'),
];
