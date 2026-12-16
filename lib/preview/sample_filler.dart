import '../design/cover_art.dart';
import '../features/library/track.dart';

/// 样例曲库的填充曲目：虚构艺人与专辑，让「本机」的行数和标签上的总数一致，
/// 长列表的滚动、首字母索引和「定位正在播放」能按真实曲库的样子出现。
///
/// 内容按序号确定生成，每次启动都相同。艺人全是虚构的，不冒用真实作品。
List<Track> sampleFiller(int count) {
  final tracks = <Track>[];
  // 中文与英文曲名各自编号，组合编号互不重复，曲名和专辑名都不撞车。
  var cnSongs = 0, enSongs = 0, cnAlbums = 0, enAlbums = 0;
  var album = 0;
  while (tracks.length < count) {
    final artist = _artists[album % _artists.length];
    final cn = artist.cn;
    final seed = 100 + album * 7;
    final year = 1994 + (album * 11) % 31;
    final quality = _qualities[(album * 5) % _qualities.length];
    final (albumTitle, _) = cn
        ? _cnTitle(cnAlbums++ * 17 + 5)
        : _enAlbum(enAlbums++ * 7 + 13);
    final length = 9 + album % 6;
    for (var n = 0; n < length && tracks.length < count; n++) {
      final i = tracks.length;
      final (title, key) = cn
          ? _cnTitle(cnSongs++ * 31)
          : _enTitle(enSongs++ * 977);
      final seconds = 150 + (i * 37) % 260;
      tracks.add(
        Track(
          id: 'f$i',
          title: title,
          artist: artist.name,
          album: albumTitle,
          quality: quality,
          duration: Duration(seconds: seconds),
          indexKey: key,
          folder: 'Music/Rips/${artist.name}/$albumTitle',
          genre: artist.genre,
          cover: CoverArt(seed),
          sampleRateHz: switch (quality.tier) {
            QualityTier.hiRes =>
              (double.parse(quality.spec.split('/').last) * 1000).round(),
            QualityTier.dsd => 2822400,
            _ => 44100,
          },
          year: year,
          trackNumber: n + 1,
        ),
      );
    }
    album++;
  }
  return tracks;
}

/// 两个中文词组成的名字与拼音首字母；[j] 在 1600 以内各不相同。
(String, String) _cnTitle(int j) {
  j %= _cnWords.length * _cnWords.length;
  final (a, key) = _cnWords[j % _cnWords.length];
  final (b, _) = _cnWords[j ~/ _cnWords.length];
  return (a == b ? a : '$a$b', key);
}

/// 英文曲名与首字母：形容词加名词，或「名词 of 名词」，首词分散在一百多个词上；
/// [j] 在两种组合总数以内各不相同。
(String, String) _enTitle(int j) {
  final pairs = _adjectives.length * _nouns.length;
  j %= pairs + _nouns.length * _nouns.length;
  if (j < pairs) {
    final title =
        '${_adjectives[j % _adjectives.length]} ${_nouns[j ~/ _adjectives.length]}';
    return (title, title[0]);
  }
  j -= pairs;
  final (a, b) = (_nouns[j % _nouns.length], _nouns[j ~/ _nouns.length]);
  final title = a == b ? a : '$a of $b';
  return (title, title[0]);
}

/// 英文专辑名：形容词加名词；[j] 在 900 以内各不相同。
(String, String) _enAlbum(int j) {
  j %= _adjectives.length * _nouns.length;
  final title =
      '${_adjectives[j % _adjectives.length]} ${_nouns[j ~/ _adjectives.length]}';
  return (title, title[0]);
}

typedef _Artist = ({String name, String genre, bool cn});

const List<_Artist> _artists = [
  (name: 'Low Tide Choir', genre: 'Indie', cn: false),
  (name: '海边旅馆', genre: '民谣', cn: true),
  (name: 'Mira Vance', genre: 'Soul', cn: false),
  (name: 'North Atlas', genre: 'Post Rock', cn: false),
  (name: '旧城灯火', genre: 'Rock', cn: true),
  (name: 'Velvet Static', genre: 'Trip Hop', cn: false),
  (name: 'Juno Park Trio', genre: 'Jazz', cn: false),
  (name: '白昼航线', genre: '华语流行', cn: true),
  (name: 'Glass Orchard', genre: 'Alternative Rock', cn: false),
  (name: 'Elsa Morrow', genre: 'Folk', cn: false),
  (name: '林间小站', genre: '民谣', cn: true),
  (name: 'Copper Moth', genre: 'Indie', cn: false),
  (name: 'The Slow Engines', genre: 'Rock', cn: false),
  (name: '夏夜电台', genre: '华语流行', cn: true),
  (name: 'Halcyon Rooms', genre: 'Electronic', cn: false),
  (name: 'Ines Duval', genre: 'Classical', cn: false),
  (name: '纸鹤乐团', genre: 'Rock', cn: true),
  (name: 'Paper Comet', genre: 'Electronic', cn: false),
  (name: 'Rowan Hale Quartet', genre: 'Jazz', cn: false),
  (name: '晚潮', genre: '民谣', cn: true),
];

const _qualities = [
  AudioQuality.lossless('FLAC'),
  AudioQuality.hiRes('24/96'),
  AudioQuality.lossless('FLAC'),
  AudioQuality.lossy('MP3', '320k'),
  AudioQuality.hiRes('24/48'),
  AudioQuality.lossless('ALAC'),
  AudioQuality.lossless('FLAC'),
  AudioQuality.lossy('AAC', '256k'),
  AudioQuality.hiRes('24/192'),
  AudioQuality.lossless('FLAC'),
  AudioQuality.dsd('DSD64'),
  AudioQuality.hiRes('24/44.1'),
];

const _adjectives = [
  'Amber',
  'Bright',
  'Quiet',
  'Distant',
  'Silver',
  'Hollow',
  'Golden',
  'Paper',
  'Midnight',
  'Northern',
  'Lucid',
  'Restless',
  'Electric',
  'Gentle',
  'Wild',
  'Faded',
  'Velvet',
  'Open',
  'Winter',
  'Static',
  'Tender',
  'Blue',
  'Echoing',
  'Under',
  'Yellow',
  'Kind',
  'Last',
  'Neon',
  'Zero',
  'Ivory',
  'Autumn',
  'Broken',
  'Crimson',
  'Dusty',
  'Early',
  'Fragile',
  'Grey',
  'Hidden',
  'Idle',
  'Jade',
  'Lonely',
  'Mellow',
  'Narrow',
  'Olive',
  'Pale',
  'Rusty',
  'Secret',
  'Tiny',
  'Urban',
  'Vivid',
  'Warm',
  'Young',
  'Copper',
  'Cold',
  'Dim',
  'Endless',
  'Floating',
  'Heavy',
  'Lazy',
  'Slow',
];

const _nouns = [
  'Harbor',
  'Lanterns',
  'Rooms',
  'Rivers',
  'Signals',
  'Gardens',
  'Light',
  'Weather',
  'Satellites',
  'Windows',
  'Ashes',
  'Tides',
  'Mirrors',
  'Highways',
  'Orchards',
  'Letters',
  'Islands',
  'Engines',
  'Shadows',
  'Fields',
  'Voices',
  'Kites',
  'Bridges',
  'Echoes',
  'Morning',
  'Stations',
  'Comets',
  'Thunder',
  'Youth',
  'Questions',
  'Avenues',
  'Balconies',
  'Canyons',
  'Daylight',
  'Embers',
  'Forests',
  'Glaciers',
  'Horizons',
  'Ink',
  'Journeys',
  'Keys',
  'Lullabies',
  'Meadows',
  'Nights',
  'Oceans',
  'Postcards',
  'Rain',
  'Seasons',
  'Trains',
  'Waves',
];

const _cnWords = [
  ('晚风', 'W'),
  ('海岸', 'H'),
  ('月台', 'Y'),
  ('灯塔', 'D'),
  ('长街', 'C'),
  ('旧梦', 'J'),
  ('山谷', 'S'),
  ('雨季', 'Y'),
  ('星河', 'X'),
  ('归途', 'G'),
  ('白鸽', 'B'),
  ('远方', 'Y'),
  ('落日', 'L'),
  ('青苔', 'Q'),
  ('秋千', 'Q'),
  ('风铃', 'F'),
  ('纸船', 'Z'),
  ('南风', 'N'),
  ('麦田', 'M'),
  ('孤岛', 'G'),
  ('信笺', 'X'),
  ('黄昏', 'H'),
  ('人海', 'R'),
  ('老街', 'L'),
  ('凌晨', 'L'),
  ('天光', 'T'),
  ('雾港', 'W'),
  ('窗台', 'C'),
  ('松林', 'S'),
  ('夜航', 'Y'),
  ('故乡', 'G'),
  ('海鸥', 'H'),
  ('春分', 'C'),
  ('列车', 'L'),
  ('北方', 'B'),
  ('木马', 'M'),
  ('玫瑰', 'M'),
  ('飞鸟', 'F'),
  ('岛屿', 'D'),
  ('银河', 'Y'),
];
