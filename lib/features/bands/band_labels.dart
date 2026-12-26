import '../../l10n/localization.dart';
import 'band_directory.dart';

String bandCategoryLabel(AppLocalizations l, String category) =>
    switch (category) {
      '' => l.bandFilter,
      '华语乐队' => l.bandChinese,
      '日系乐队' => l.bandJapanese,
      '日本女子乐队' => l.bandGirls,
      '欧美乐队' => l.bandWestern,
      '古典乐团' => l.bandClassical,
      '前卫摇滚' => l.bandProgressive,
      '其他企划' => l.bandProjects,
      extraBands => l.bandExtra,
      _ => category,
    };

String bandCaption(AppLocalizations l, Band band) {
  if (band.members.isEmpty) return band.city ?? '';
  final current = band.members.length - band.touring - band.former;
  return [
    if (current > 0) l.bandMemberCount(current),
    if (band.former > 0) l.bandFormerCount(band.former),
    if (band.touring > 0) l.bandTourCount(band.touring),
  ].join(' · ');
}

String? bandRoleKey(BandMember member) {
  const instruments = {
    'vocals': '演唱',
    'guitar': '吉他',
    'bass': '贝斯',
    'drums': '鼓',
    'keys': '键盘',
    'violin': '小提琴',
    'vocalguitar': '演唱 / 吉他',
    'composer': '作曲',
    'drumspiano': '鼓 / 钢琴',
  };
  return member.role ?? instruments[member.instrument];
}

String bandRole(AppLocalizations l, BandMember member) {
  const roles = [
    '演唱',
    '吉他',
    '贝斯',
    '鼓',
    '键盘',
    '小提琴',
    '作曲',
    '钢琴',
    '主唱',
    '说唱',
    '舞蹈',
    '制作',
  ];
  final translated = l.bandInstruments.split('|');
  final role = bandRoleKey(member);
  if (role == null) return '';
  return role
      .split(' / ')
      .map((r) {
        final i = roles.indexOf(r);
        return i < 0 || i >= translated.length ? r : translated[i];
      })
      .join(' / ');
}
