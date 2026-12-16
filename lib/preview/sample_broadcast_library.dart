import 'dart:typed_data';

import 'package:echo_platform/echo_platform.dart';

import '../features/broadcast/recommended_stations.dart';

/// 互联页电台与播客的样例目录：我的电台、我的订阅都存在内存里，电台分类每页 20 个、
/// 共三页，播客榜单每个分类 20 个；读取带一点延迟以便看到加载态。播放只登记不出声。
class SampleBroadcastLibrary implements BroadcastLibrary {
  SampleBroadcastLibrary();

  static const _delay = Duration(milliseconds: 350);
  static const _pageSize = 20;
  static const _pages = 3;

  final _saved = <BroadcastStation>[
    for (final s in recommendedStations.take(2))
      BroadcastStation(
        id: s.id,
        name: s.name,
        url: s.url,
        genre: s.genre,
        codec: s.codec,
        favorite: true,
      ),
  ];

  static const _seeds = {
    '': ['Radio Paradise', 'KEXP', 'BBC Radio 1', 'NPR News', 'Jazz24'],
    'news': ['NPR News', 'BBC World Service', 'France Info', 'CNR 中国之声'],
    'pop': ['Hits FM', 'Pop Station', 'Top 40 Live', 'Kiss FM'],
    'rock': ['Classic Rock FM', 'Rock Antenne', 'Indie Wave', 'Alt Nation'],
    'jazz': ['Jazz24', 'Smooth Jazz Lounge', 'KJazz 88.1', 'Swiss Jazz'],
    'classical': ['Classic FM', 'Radio Swiss Classic', 'WQXR', 'BR-Klassik'],
    'electronic': ['Groove Salad', 'Deep House Radio', 'Techno Live', 'DI FM'],
    'lofi': ['Lofi Girl Radio', 'Chillhop', 'Study Beats', 'Lo-fi Cafe'],
    'CN': ['央广中国之声', '央广音乐之声', '北京音乐广播', '上海流行音乐 LoveRadio'],
    'HK': ['香港电台第一台', '香港电台第二台', '商业电台叱咤903', '新城知讯台'],
    'TW': ['中广流行网', 'ICRT', '飞碟电台', 'Hit FM 联播网'],
    'JP': ['J-Pop Powerplay', 'NHK World', 'Tokyo FM', 'Anime Radio'],
    'KR': ['KBS Cool FM', 'Arirang Radio', 'K-Pop Hits', 'MBC FM4U'],
    'US': ['KEXP', 'WNYC', 'KCRW', 'Hot 97'],
    'GB': ['BBC Radio 1', 'BBC Radio 6 Music', 'Capital FM', 'Jazz FM'],
    'FR': ['FIP', 'France Inter', 'Radio Nova', 'NRJ'],
  };

  List<BroadcastStation> _directory(String key) {
    final seeds = _seeds[key] ?? _seeds['']!;
    final genre =
        const {
          'news': '新闻',
          'pop': '流行',
          'rock': '摇滚',
          'jazz': '爵士',
          'classical': '古典',
          'electronic': '电子',
          'lofi': 'Lo-fi',
        }[key] ??
        (key.isEmpty ? '热门' : '');
    return [
      for (var i = 0; i < _pageSize * _pages; i++)
        BroadcastStation(
          id: 'sample-$key-$i',
          name: i < seeds.length
              ? seeds[i]
              : '${seeds[i % seeds.length]} ${(88 + i * .4).toStringAsFixed(1)}',
          url: 'https://radio.example/$key/$i',
          genre: genre,
          codec: const ['MP3 128k', 'AAC 96k', 'HLS', 'FLAC'][i % 4],
        ),
    ];
  }

  @override
  Future<List<BroadcastStation>> stations() async {
    await Future<void>.delayed(_delay);
    return List.of(_saved);
  }

  @override
  Future<List<BroadcastStation>> searchRadio(String query) async {
    await Future<void>.delayed(_delay);
    final q = query.toLowerCase();
    final seen = <String>{};
    return [
      for (final key in _seeds.keys)
        for (final s in _directory(key).take(4))
          if (s.name.toLowerCase().contains(q) && seen.add(s.name)) s,
    ];
  }

  @override
  Future<RadioDirectoryPage> browseRadio({
    String tag = '',
    String countryCode = '',
    int page = 0,
  }) async {
    await Future<void>.delayed(_delay);
    final all = _directory(countryCode.isNotEmpty ? countryCode : tag);
    final rows = all.skip(page * _pageSize).take(_pageSize).toList();
    return RadioDirectoryPage(rows, (page + 1) * _pageSize < all.length);
  }

  @override
  Future<List<BroadcastStation>> addStation(String name, String url) async {
    _saved.add(
      BroadcastStation(id: 'saved-${_saved.length}', name: name, url: url),
    );
    return List.of(_saved);
  }

  @override
  Future<List<BroadcastStation>> favoriteStation(
    BroadcastStation station,
  ) async {
    final i = _saved.indexWhere((s) => s.url == station.url);
    final next = BroadcastStation(
      id: station.id,
      name: station.name,
      url: station.url,
      genre: station.genre,
      codec: station.codec,
      artwork: station.artwork,
      favorite: i < 0 || !_saved[i].favorite,
    );
    i < 0 ? _saved.add(next) : _saved[i] = next;
    return List.of(_saved);
  }

  @override
  Future<List<BroadcastStation>> deleteStation(String id) async {
    _saved.removeWhere((s) => s.id == id);
    return List.of(_saved);
  }

  @override
  Future<void> playRadio(
    BroadcastStation station, {
    Uint8List? artwork,
  }) async {}

  // ---- 播客：目录榜单、我的订阅和单集都在内存里 ----

  static const _shows = {
    '': [
      ('早咖啡快讯', '晨间编辑部'),
      ('慢慢说', '林间'),
      ('夜航', '夜航电台'),
      ('城市漫游', '步行者'),
      ('书页之间', '纸上客'),
      ('科技周报', '比特社'),
      ('历史的回声', '旧时光'),
      ('一日一谈', '闲话铺'),
    ],
    '1489': [('每日新闻 7 点', '晨间编辑部'), ('环球简报', '地球村'), ('深度报道', '调查组')],
    '1321': [('商业内参', '财经观察'), ('创业那些事', '车库'), ('理财小课', '钱包')],
    '1318': [('科技周报', '比特社'), ('代码与咖啡', '程序员老王'), ('AI 每日', '模型观察')],
    '1324': [('城市漫游', '步行者'), ('一日一谈', '闲话铺'), ('人间小事', '街角')],
    '1301': [('书页之间', '纸上客'), ('电影放映室', '光影'), ('设计闲谈', '像素')],
    '1303': [('脱口秀后台', '笑场'), ('段子研究所', '谐音梗'), ('周末不加班', '摸鱼')],
    '1487': [('历史的回声', '旧时光'), ('王朝往事', '史官'), ('考古现场', '探方')],
    '1304': [('英语每天十分钟', '晨读'), ('学习方法论', '笔记'), ('冷知识', '百科')],
  };

  PodcastDirectoryShow _show(String genre, int i, (String, String) row) =>
      PodcastDirectoryShow(
        id: 'show-$genre-$i',
        title: row.$1,
        author: row.$2,
        feedUrl: 'https://podcast.example/${Uri.encodeComponent(row.$1)}.xml',
      );

  List<PodcastDirectoryShow> _chart(String genre) {
    final rows = _shows[genre] ?? _shows['']!;
    return [
      for (var i = 0; i < 20; i++)
        _show(
          genre,
          i,
          i < rows.length
              ? rows[i]
              : (
                  '${rows[i % rows.length].$1} ${i ~/ rows.length + 1}',
                  rows[i % rows.length].$2,
                ),
        ),
    ];
  }

  late final _feeds = <PodcastFeed>[
    for (final show in _chart('').take(2))
      PodcastFeed(
        id: 'feed-${show.id}',
        title: show.title,
        author: show.author,
        url: show.feedUrl,
      ),
  ];
  final _played = <String>{};

  @override
  Future<List<PodcastFeed>> feeds() async {
    await Future<void>.delayed(_delay);
    return List.of(_feeds);
  }

  @override
  Future<List<PodcastDirectoryShow>> topPodcasts({
    String genre = '',
    String country = 'cn',
  }) async {
    await Future<void>.delayed(_delay);
    return _chart(genre);
  }

  @override
  Future<List<PodcastDirectoryShow>> searchPodcasts(
    String term, {
    String country = 'cn',
  }) async {
    await Future<void>.delayed(_delay);
    final q = term.toLowerCase();
    final seen = <String>{};
    return [
      for (final genre in _shows.keys)
        for (final show in _chart(genre).take(3))
          if ((show.title.toLowerCase().contains(q) ||
                  show.author.toLowerCase().contains(q)) &&
              seen.add(show.title))
            show,
    ];
  }

  @override
  Future<PodcastFeed> subscribe(String raw) async {
    await Future<void>.delayed(_delay);
    // 与平台相同：缺协议补 https；小宇宙页面和网页地址给出对应的失败原因。
    final url = raw.contains('://') ? raw : 'https://$raw';
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      throw const PodcastSubscribeException(
        PodcastSubscribeFailure.invalidAddress,
      );
    }
    if (uri.host.endsWith('xiaoyuzhoufm.com')) {
      throw const PodcastSubscribeException(
        PodcastSubscribeFailure.noPublicFeed,
      );
    }
    if (uri.path.endsWith('.html')) {
      throw const PodcastSubscribeException(PodcastSubscribeFailure.notFeed);
    }
    for (final feed in _feeds) {
      if (feed.url == url) return feed;
    }
    final show = [
      for (final genre in _shows.keys) ..._chart(genre),
    ].where((s) => s.feedUrl == url).firstOrNull;
    final feed = PodcastFeed(
      id: 'feed-${_feeds.length}-${url.hashCode}',
      title: show?.title ?? Uri.parse(url).host,
      author: show?.author ?? '',
      url: url,
    );
    _feeds.add(feed);
    return feed;
  }

  @override
  Future<PodcastFeed> refreshFeed(String id) async =>
      _feeds.firstWhere((f) => f.id == id);

  @override
  Future<void> unfollow(String id) async =>
      _feeds.removeWhere((f) => f.id == id);

  List<PodcastEpisode> _episodes(String feedId) => [
    for (var i = 0; i < 12; i++)
      PodcastEpisode(
        id: '$feedId-ep$i',
        title: 'EP.${40 - i} ${const ['开场闲聊', '一周回顾', '听众来信', '深夜长谈'][i % 4]}',
        published: DateTime(2026, 12, 3).subtract(Duration(days: i * 7)),
        duration: Duration(minutes: 38 + i * 3),
        position: i == 0 ? const Duration(minutes: 12) : Duration.zero,
        played: _played.contains('$feedId-ep$i'),
      ),
  ];

  @override
  Future<PodcastEpisodePage> episodes(
    String id, {
    String query = '',
    int page = 0,
  }) async {
    await Future<void>.delayed(_delay);
    final q = query.toLowerCase();
    return PodcastEpisodePage([
      for (final e in _episodes(id))
        if (q.isEmpty || e.title.toLowerCase().contains(q)) e,
    ], false);
  }

  @override
  Future<PodcastEpisode?> continueEpisode(String id) async =>
      _episodes(id).first;

  @override
  Future<void> playEpisode(String id, {bool restart = false}) async {}

  @override
  Future<void> markPlayed(String id, bool played) async =>
      played ? _played.add(id) : _played.remove(id);

  @override
  Stream<void> get podcastProgress => const Stream.empty();
}
