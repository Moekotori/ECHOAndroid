import 'package:echo_platform/echo_platform.dart';

/// Guangzhou municipal and Guangdong provincial stations carried by Qingting FM.
const guangzhouStations = [
  BroadcastStation(
    id: 'guangzhou-news',
    name: '广州新闻资讯广播 FM96.2',
    url: 'https://lhttp.qtfm.cn/live/4848/64k.mp3',
    genre: '新闻 · 民生',
  ),
  BroadcastStation(
    id: 'guangzhou-traffic',
    name: '广州交通广播 FM106.1',
    url: 'https://lhttp.qtfm.cn/live/4955/64k.mp3',
    genre: '交通 · 路况',
  ),
  BroadcastStation(
    id: 'guangzhou-music',
    name: '广州汽车音乐电台 FM102.7',
    url: 'https://lhttp.qtfm.cn/live/20192/64k.mp3',
    genre: '音乐',
  ),
  BroadcastStation(
    id: 'guangdong-pearl',
    name: '广东珠江经济台 FM97.4',
    url: 'https://lhttp.qtfm.cn/live/1259/64k.mp3',
    genre: '财经 · 生活',
  ),
  BroadcastStation(
    id: 'guangdong-music',
    name: '广东音乐之声 FM99.3',
    url: 'https://lhttp.qtfm.cn/live/1260/64k.mp3',
    genre: '音乐',
  ),
  BroadcastStation(
    id: 'guangdong-life',
    name: '广东南方生活广播 FM93.6',
    url: 'https://lhttp.qtfm.cn/live/468/64k.mp3',
    genre: '粤语 · 生活',
  ),
  BroadcastStation(
    id: 'guangdong-traffic',
    name: '广东羊城交通广播 FM105.2',
    url: 'https://lhttp.qtfm.cn/live/1262/64k.mp3',
    genre: '交通 · 路况',
  ),
  BroadcastStation(
    id: 'guangdong-news',
    name: '广东新闻广播 FM91.4',
    url: 'https://lhttp.qtfm.cn/live/1254/64k.mp3',
    genre: '新闻',
  ),
  BroadcastStation(
    id: 'guangdong-city',
    name: '广东城市之声 FM103.6',
    url: 'https://lhttp.qtfm.cn/live/469/64k.mp3',
    genre: '城市生活 · 音乐',
  ),
  // Below: from the PC directory (ECHO-GPUI `internet_radio/directory/
  // chinese_stations.tsv`, 76419b6e); streams answered on 2026-12-06.
  BroadcastStation(
    id: 'guangzhou-myfm',
    name: 'MY FM 全国音乐频道 · 广州',
    url: 'https://lhttp.qtfm.cn/live/20194/64k.mp3',
    genre: '音乐 · 潮流',
  ),
  BroadcastStation(
    id: 'guangzhou-panyu',
    name: '番禺广播电台',
    url: 'https://lhttp.qtfm.cn/live/20212427/64k.mp3',
    genre: '粤语 · 资讯',
  ),
  BroadcastStation(
    id: 'guangdong-pearl-voice',
    name: '广东珠江之声',
    url: 'https://lhttp.qtfm.cn/live/470/64k.mp3',
    genre: '粤语 · 生活',
  ),
  BroadcastStation(
    id: 'guangdong-sports',
    name: '广东文体广播',
    url: 'https://lhttp.qtfm.cn/live/471/64k.mp3',
    genre: '文体 · 粤语',
  ),
  BroadcastStation(
    id: 'guangdong-stocks',
    name: '广东股市广播',
    url: 'https://lhttp.qtfm.cn/live/4847/64k.mp3',
    genre: '财经 · 股市',
  ),
  BroadcastStation(
    id: 'liangguang-music',
    name: '两广之声音乐台',
    url: 'https://lhttp.qtfm.cn/live/20500149/64k.mp3',
    genre: '粤语 · 金曲',
  ),
  BroadcastStation(
    id: 'shenzhen-music',
    name: '深圳飞扬971 FM97.1',
    url: 'https://lhttp.qtfm.cn/live/1271/64k.mp3',
    genre: '音乐',
  ),
  BroadcastStation(
    id: 'shenzhen-car',
    name: '深圳私家车广播 FM94.2',
    url: 'https://lhttp.qtfm.cn/live/1273/64k.mp3',
    genre: '音乐 · 路况',
  ),
  BroadcastStation(
    id: 'shenzhen-traffic',
    name: '深圳交通广播',
    url: 'https://lhttp.qtfm.cn/live/1272/64k.mp3',
    genre: '交通 · 路况',
  ),
  BroadcastStation(
    id: 'zhuhai-traffic',
    name: '珠海交通广播 FM87.5',
    url: 'https://lhttp.qtfm.cn/live/1275/64k.mp3',
    genre: '交通 · 经济',
  ),
  BroadcastStation(
    id: 'zhongshan-general',
    name: '中山综合广播',
    url: 'https://lhttp.qtfm.cn/live/1277/64k.mp3',
    genre: '粤语 · 综合',
  ),
  BroadcastStation(
    id: 'shunde-music',
    name: '顺德音乐之声',
    url: 'https://lhttp.qtfm.cn/live/20500150/64k.mp3',
    genre: '粤语 · 金曲',
  ),
  BroadcastStation(
    id: 'heshan-music',
    name: '湾区音乐台 · 鹤山',
    url: 'https://lhttp.qtfm.cn/live/20500163/64k.mp3',
    genre: '粤语 · 金曲',
  ),
  BroadcastStation(
    id: 'huaiji-music',
    name: '怀集音乐之声',
    url: 'https://lhttp.qtfm.cn/live/4804/64k.mp3',
    genre: '音乐 · 金曲',
  ),
];

/// Public streams published by ECHO, CNR, Radio Paradise, KEXP and SomaFM.
const recommendedStations = [
  BroadcastStation(
    id: 'echo-official-radio',
    name: 'ECHO Radio',
    url: 'https://echonext.moe/radio/stream',
    genre: '音乐',
  ),
  BroadcastStation(
    id: 'cnr-china',
    name: '央广中国之声',
    url: 'https://ngcdn001.cnr.cn/live/zgzs/index.m3u8',
    genre: '新闻',
    codec: 'HLS',
  ),
  BroadcastStation(
    id: 'cnr-music',
    name: '央广音乐之声',
    url: 'https://ngcdn001.cnr.cn/live/yyzs/index.m3u8',
    genre: '华语流行',
    codec: 'HLS',
  ),
  BroadcastStation(
    id: 'radio-paradise',
    name: 'Radio Paradise',
    url: 'https://stream.radioparadise.com/mp3-128',
    genre: '流行 · 摇滚 · 世界音乐',
  ),
  BroadcastStation(
    id: 'kexp',
    name: 'KEXP',
    url: 'https://kexp.streamguys1.com/kexp160.aac',
    genre: '独立音乐',
  ),
  BroadcastStation(
    id: 'somafm-groove-salad',
    name: 'Groove Salad',
    url: 'https://ice5.somafm.com/groovesalad-128-mp3',
    genre: 'Downtempo · Chillout',
  ),
  BroadcastStation(
    id: 'somafm-drone-zone',
    name: 'Drone Zone',
    url: 'https://ice6.somafm.com/dronezone-128-mp3',
    genre: '氛围音乐',
  ),
  BroadcastStation(
    id: 'somafm-secret-agent',
    name: 'Secret Agent',
    url: 'https://ice5.somafm.com/secretagent-128-mp3',
    genre: 'Lounge · 爵士',
  ),
];

/// Bundled cover art for the stations above, copied from the PC client
/// (ECHO-GPUI `crates/echo-gpui/assets/broadcast`, f146f6f8) and downscaled.
const _bundledArt = {
  'guangzhou-news': 'news',
  'guangzhou-traffic': 'locations',
  'guangzhou-music': 'jpop',
  'guangdong-pearl': 'talk',
  'guangdong-music': 'jrock',
  'guangdong-life': 'folk',
  'guangdong-traffic': 'locations',
  'guangdong-news': 'news',
  'guangdong-city': 'hiphop',
  'guangzhou-myfm': 'pop',
  'guangzhou-panyu': 'talk',
  'guangdong-pearl-voice': 'folk',
  'guangdong-sports': 'rock',
  'guangdong-stocks': 'talk',
  'liangguang-music': 'easy',
  'shenzhen-music': 'pop',
  'shenzhen-car': 'locations',
  'shenzhen-traffic': 'locations',
  'zhuhai-traffic': 'locations',
  'zhongshan-general': 'news',
  'shunde-music': 'jrock',
  'heshan-music': 'country',
  'huaiji-music': 'easy',
  'echo-official-radio': 'echo-radio',
  'cnr-china': 'news',
  'cnr-music': 'pop',
  'radio-paradise': 'rock',
  'kexp': 'country',
  'somafm-groove-salad': 'electronic',
  'somafm-drone-zone': 'easy',
  'somafm-secret-agent': 'jazz',
};

final _builtInByUrl = {
  for (final station in [...guangzhouStations, ...recommendedStations])
    station.url: station,
};

/// The bundled cover for a built-in stream, matched by URL so a station the
/// user saved from the recommendations keeps its picture.
String? bundledStationArt(String url) => switch (_builtInByUrl[url]?.id) {
  final id? when _bundledArt[id] != null =>
    'assets/broadcast/${_bundledArt[id]}.webp',
  _ => null,
};

/// The station's own genre, or the built-in one when a saved copy has none.
String stationGenre(BroadcastStation station) => station.genre.isNotEmpty
    ? station.genre
    : _builtInByUrl[station.url]?.genre ?? '';
