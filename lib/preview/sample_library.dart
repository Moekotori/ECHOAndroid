import 'package:flutter/foundation.dart';

import '../design/cover_art.dart';
import '../features/home/home_feed.dart';
import '../features/library/library_browse.dart';
import '../features/library/playlist.dart';
import '../features/library/track.dart';
import 'pc_preview_songs.dart';
import 'sample_filler.dart';

Track _t(
  String id,
  String title,
  String artist,
  String album,
  AudioQuality q,
  String d,
  String key,
  int seed, {
  bool fav = false,
  int plays = 0,
  int? year,
}) {
  final parts = d.split(':').map(int.parse).toList();
  final genre = _genres[artist] ?? '';
  return Track(
    id: id,
    title: title,
    artist: artist,
    album: album,
    quality: q,
    duration: Duration(minutes: parts[0], seconds: parts[1]),
    indexKey: key,
    folder: 'Music/$artist',
    genre: genre,
    cover: CoverArt(seed),
    favorite: fav,
    playCount: plays,
    sampleRateHz: switch (q.tier) {
      QualityTier.hiRes =>
        (double.parse(q.spec.split('/').last) * 1000).round(),
      QualityTier.dsd => 2822400,
      _ => 44100,
    },
    year: year,
  );
}

/// 样例曲目的流派按艺人给，流派页能分出几组；一位艺人留空，演示「未知流派」。
const _genres = {
  'Radiohead': 'Alternative Rock',
  'Queen': 'Rock',
  'Pink Floyd': 'Rock',
  'Eagles': 'Rock',
  'Miles Davis': 'Jazz',
  'Sade': 'Soul',
  'Tracy Chapman': 'Folk',
  'Massive Attack': 'Trip Hop',
  'Debussy': 'Classical',
  '宋冬野': '民谣',
  '赵雷': '民谣',
  '陈鸿宇': '民谣',
  '朴树': '民谣',
  '逃跑计划': 'Rock',
  '周杰伦': '华语流行',
  '刘若英': '华语流行',
  '薛之谦': '华语流行',
};

const _flac = AudioQuality.lossless('FLAC');
const _r96 = AudioQuality.hiRes('24/96');
const _dsd = AudioQuality.dsd('DSD64');

/// 固定样例曲库：本机与 MyGO 两个来源、首页内容。用于样例模式和界面开发。
class SampleLibrary implements LibraryCatalog, PlaylistAuthoring {
  SampleLibrary();

  static const device = LibrarySource(
    id: 'device',
    name: '本机',
    kind: SourceKind.device,
    trackCount: 2418,
  );
  static const pc = LibrarySource(
    id: 'pc-study',
    name: 'MyGO',
    kind: SourceKind.pc,
    trackCount: 9302,
  );

  final local = <Track>[
    ...PcPreviewSongs.tracks,
    _t('l1', '安河桥', '宋冬野', '安和桥北', _flac, '4:03', 'A', 3),
    _t(
      'l2',
      'Bohemian Rhapsody',
      'Queen',
      'A Night at the Opera',
      const AudioQuality.hiRes('24/96'),
      '5:55',
      'B',
      11,
      fav: true,
      plays: 9,
    ),
    _t(
      'l3',
      '成都',
      '赵雷',
      '无法长大',
      const AudioQuality.lossless('WAV'),
      '5:28',
      'C',
      7,
    ),
    _t(
      'l4',
      'Clair de Lune',
      'Debussy',
      'Suite bergamasque',
      const AudioQuality.dsd('DSD64'),
      '5:41',
      'C',
      19,
    ),
    _t(
      'l5',
      '光年之外',
      'G.E.M. 邓紫棋',
      '光年之外',
      const AudioQuality.hiRes('24/48'),
      '3:55',
      'G',
      23,
    ),
    _t(
      'l6',
      '后来',
      '刘若英',
      '我等你',
      const AudioQuality.lossless('ALAC'),
      '5:41',
      'H',
      5,
      fav: true,
      plays: 12,
    ),
    _t(
      'l7',
      'Hotel California',
      'Eagles',
      'Hotel California',
      const AudioQuality.hiRes('24/192'),
      '6:30',
      'H',
      29,
    ),
    _t(
      'l16',
      'Idioteque',
      'Radiohead',
      'Kid A',
      const AudioQuality.hiRes('24/96', codec: 'TAK'),
      '5:09',
      'I',
      67,
      year: 2000,
    ),
    _t(
      'l17',
      'Karma Police',
      'Radiohead',
      'OK Computer',
      const AudioQuality.hiRes('24/44.1'),
      '4:21',
      'K',
      89,
      year: 1997,
    ),
    _t('l8', '南方姑娘', '赵雷', '赵小雷', _flac, '5:22', 'N', 13, fav: true, plays: 23),
    _t(
      'l9',
      '平凡之路',
      '朴树',
      '猎户星座',
      const AudioQuality.hiRes('24/96'),
      '5:02',
      'P',
      17,
    ),
    _t(
      'l10',
      '晴天',
      '周杰伦',
      '叶惠美',
      const AudioQuality.lossy('AAC', '256k'),
      '4:29',
      'Q',
      31,
    ),
    _t(
      'l11',
      'So What',
      'Miles Davis',
      'Kind of Blue',
      const AudioQuality.dsd('DSD64'),
      '9:22',
      'S',
      37,
      fav: true,
      year: 1959,
    ),
    _t(
      'l12',
      'Teardrop',
      'Massive Attack',
      'Mezzanine',
      const AudioQuality.hiRes('24/44.1'),
      '5:29',
      'T',
      41,
    ),
    _t(
      'l13',
      'Time',
      'Pink Floyd',
      'The Dark Side of the Moon',
      const AudioQuality.hiRes('24/192', codec: 'AIFF'),
      '6:53',
      'T',
      43,
      plays: 17,
    ),
    _t(
      'l14',
      'Weird Fishes/Arpeggi',
      'Radiohead',
      'In Rainbows',
      const AudioQuality.hiRes('24/96'),
      '5:18',
      'W',
      47,
      fav: true,
      year: 2007,
    ),
    _t(
      'l15',
      '夜空中最亮的星',
      '逃跑计划',
      '世界',
      const AudioQuality.lossy('MP3', '320k'),
      '4:12',
      'Y',
      53,
    ),
  ];

  late final remote = <Track>[
    _t(
      'p1',
      'Blue in Green',
      'Miles Davis',
      'Kind of Blue',
      const AudioQuality.dsd('DSD64'),
      '5:37',
      'B',
      37,
    ),
    _t(
      'p2',
      "Comptine d'un autre été",
      'Yann Tiersen',
      'Amélie',
      const AudioQuality.hiRes('24/96'),
      '2:20',
      'C',
      61,
    ),
    _t('p3', '董小姐', '宋冬野', '安和桥北', _flac, '5:30', 'D', 3),
    _t(
      'p4',
      'Everything In Its Right Place',
      'Radiohead',
      'Kid A',
      const AudioQuality.hiRes('24/96'),
      '4:11',
      'E',
      67,
    ),
    _t(
      'p5',
      'Fast Car',
      'Tracy Chapman',
      'Tracy Chapman',
      const AudioQuality.hiRes('24/192'),
      '4:56',
      'F',
      71,
    ),
    _t('p6', '理想三旬', '陈鸿宇', '浓烟下的诗歌电台', _flac, '3:30', 'L', 73),
    _t(
      'p7',
      'Nude',
      'Radiohead',
      'In Rainbows',
      const AudioQuality.hiRes('24/96'),
      '4:15',
      'N',
      47,
    ),
    _t(
      'p8',
      'Smooth Operator',
      'Sade',
      'Diamond Life',
      const AudioQuality.hiRes('24/96'),
      '4:58',
      'S',
      79,
    ),
    local.firstWhere((t) => t.id == 'l12'),
    _t('p10', '演员', '薛之谦', '绅士', _flac, '4:21', 'Y', 83),
  ];

  Track track(String id) => [...local, ...remote].firstWhere((t) => t.id == id);

  /// 两张完整专辑，让专辑页有真实长度的曲目单。已在曲库里的那首沿用同一曲目。
  late final _fullAlbums = <String, List<Track>>{
    'In Rainbows': [
      _t('ir1', '15 Step', 'Radiohead', 'In Rainbows', _r96, '3:57', '#', 47),
      _t(
        'ir2',
        'Bodysnatchers',
        'Radiohead',
        'In Rainbows',
        _r96,
        '4:02',
        '#',
        47,
      ),
      _t('ir3', 'Nude', 'Radiohead', 'In Rainbows', _r96, '4:15', '#', 47),
      track('l14'),
      _t(
        'ir5',
        'All I Need',
        'Radiohead',
        'In Rainbows',
        _r96,
        '3:48',
        '#',
        47,
      ),
      _t('ir6', 'Faust Arp', 'Radiohead', 'In Rainbows', _r96, '2:09', '#', 47),
      _t(
        'ir7',
        'Reckoner',
        'Radiohead',
        'In Rainbows',
        _r96,
        '4:50',
        '#',
        47,
        fav: true,
      ),
      _t(
        'ir8',
        'House of Cards',
        'Radiohead',
        'In Rainbows',
        _r96,
        '5:28',
        '#',
        47,
      ),
      _t(
        'ir9',
        'Jigsaw Falling into Place',
        'Radiohead',
        'In Rainbows',
        _r96,
        '4:08',
        '#',
        47,
      ),
      _t(
        'ir10',
        'Videotape',
        'Radiohead',
        'In Rainbows',
        _r96,
        '4:39',
        '#',
        47,
      ),
    ],
    'Kind of Blue': [
      track('l11'),
      _t(
        'kb2',
        'Freddie Freeloader',
        'Miles Davis',
        'Kind of Blue',
        _dsd,
        '9:46',
        '#',
        37,
      ),
      _t(
        'kb3',
        'Blue in Green',
        'Miles Davis',
        'Kind of Blue',
        _dsd,
        '5:37',
        '#',
        37,
      ),
      _t(
        'kb4',
        'All Blues',
        'Miles Davis',
        'Kind of Blue',
        _dsd,
        '11:33',
        '#',
        37,
      ),
      _t(
        'kb5',
        'Flamenco Sketches',
        'Miles Davis',
        'Kind of Blue',
        _dsd,
        '9:26',
        '#',
        37,
      ),
    ],
  };

  Album _album(String id) {
    final t = track(id);
    return Album(title: t.album, artist: t.artist, lead: t);
  }

  @override
  List<LibrarySource> get sources => const [device, pc];

  /// 本机全部曲目：精选的 [local] 加上虚构填充，行数等于 [device] 标签上的总数，
  /// 按曲目页默认的标题顺序排好。
  late final deviceTracks = [
    ...local,
    ...sampleFiller(device.trackCount - local.length),
  ]..sort(LibraryBrowse(BrowseSort.title).compareTracks);

  @override
  List<Track> tracksOf(LibrarySource source) =>
      source.kind == SourceKind.pc ? remote : deviceTracks;

  @override
  List<Track> albumTracks(LibrarySource source, Album album) {
    final full = source.kind == SourceKind.device
        ? _fullAlbums[album.title]
        : null;
    if (full != null && full.first.artist == album.artist) return full;
    return [
      for (final t in tracksOf(source))
        if (t.album == album.title && t.artist == album.artist) t,
    ];
  }

  @override
  List<Playlist> playlistsOf(LibrarySource source) =>
      source.kind == SourceKind.pc ? _pcPlaylists : _devicePlaylists;

  /// 样例里只有本机歌单能新建，和正式版一致：电脑歌单经 Echo Link 只读。
  @override
  bool canCreatePlaylist(LibrarySource source) =>
      source.kind == SourceKind.device;

  final _playlistChanges = ValueNotifier(0);

  @override
  Listenable get playlistChanges => _playlistChanges;

  var _created = 0;

  /// 新歌单排在「我喜欢」之后，即最近修改的最前面。只存在内存里。
  @override
  Future<Playlist> createPlaylist(LibrarySource source, String name) async {
    if (!canCreatePlaylist(source)) {
      throw StateError('Playlists on ${source.id} are read-only');
    }
    final list = Playlist(
      id: 'new-${++_created}',
      name: name,
      tracks: const [],
    );
    _devicePlaylists.insert(1, list);
    _playlistChanges.value++;
    return list;
  }

  @override
  bool canEdit(LibrarySource source, Playlist playlist) =>
      canCreatePlaylist(source) && !playlist.favorites;

  /// 歌单当前的那份；不能编辑或已删除时抛出。
  Playlist _editable(LibrarySource source, Playlist playlist) {
    final at = _devicePlaylists.indexOf(playlist);
    if (at < 0 || !canEdit(source, playlist)) {
      throw StateError('Playlist ${playlist.id} cannot be edited');
    }
    return _devicePlaylists[at];
  }

  /// 存回改过的歌单，按最近修改移到「我喜欢」之后。
  void _save(Playlist current, {String? name, List<Track>? tracks}) {
    _devicePlaylists
      ..remove(current)
      ..insert(
        1,
        Playlist(
          id: current.id,
          name: name ?? current.name,
          note: current.note,
          tracks: tracks ?? current.tracks,
        ),
      );
    _playlistChanges.value++;
  }

  @override
  Future<int> addToPlaylist(
    LibrarySource source,
    Playlist playlist,
    List<Track> tracks,
  ) async {
    if (playlist.favorites && canCreatePlaylist(source)) {
      // 「我喜欢」固定在最前，加歌即收藏。
      final current = _devicePlaylists.first;
      final members = [
        ...current.tracks,
        for (final track in tracks)
          if (!current.tracks.contains(track)) track,
      ];
      final added = members.length - current.tracks.length;
      if (added > 0) {
        _devicePlaylists[0] = Playlist(
          id: current.id,
          name: current.name,
          favorites: true,
          tracks: members,
        );
        _playlistChanges.value++;
      }
      return added;
    }
    final current = _editable(source, playlist);
    final members = [...current.tracks];
    for (final track in tracks) {
      if (!members.contains(track)) members.add(track);
    }
    final added = members.length - current.tracks.length;
    if (added > 0) _save(current, tracks: members);
    return added;
  }

  @override
  Future<int> removeFromPlaylist(
    LibrarySource source,
    Playlist playlist,
    List<Track> tracks,
  ) async {
    final current = _editable(source, playlist);
    final members = [
      for (final track in current.tracks)
        if (!tracks.contains(track)) track,
    ];
    final removed = current.tracks.length - members.length;
    if (removed > 0) _save(current, tracks: members);
    return removed;
  }

  @override
  Future<void> movePlaylistTrack(
    LibrarySource source,
    Playlist playlist,
    int from,
    int to,
  ) async {
    final current = _editable(source, playlist);
    if (from == to) return;
    final members = [...current.tracks];
    members.insert(to, members.removeAt(from));
    _save(current, tracks: members);
  }

  @override
  Future<void> renamePlaylist(
    LibrarySource source,
    Playlist playlist,
    String name,
  ) async => _save(_editable(source, playlist), name: name);

  @override
  Future<void> deletePlaylist(LibrarySource source, Playlist playlist) async {
    _devicePlaylists.remove(_editable(source, playlist));
    _playlistChanges.value++;
  }

  Playlist _list(
    String id,
    String name,
    List<String> ids, [
    String note = '',
  ]) => Playlist(
    id: id,
    name: name,
    note: note,
    tracks: [for (final i in ids) track(i)],
  );

  late final _devicePlaylists = [
    Playlist(
      id: 'fav',
      name: '我喜欢',
      favorites: true,
      tracks: [
        for (final t in local)
          if (t.favorite) t,
      ],
    ),
    _list('night-drive', '深夜开车', [
      'l14',
      'l13',
      'l6',
      'l2',
      'l9',
      'l11',
    ], '车窗半开，音量调小一格。'),
    _list('folk-city', '民谣与城市', ['l8', 'l3', 'l1', 'l6', 'l16']),
    _list('hires', 'Hi-Res 试音', [
      'l11',
      'l12',
      'l9',
      'l14',
      'l2',
    ], '换新耳机或 DAC 时先听这一张。'),
    _list('run', '跑步', ['l2', 'l4', 'l13', 'l8', 'l17', 'l5']),
    _list('rain', '雨天', ['l9', 'l13', 'l3', 'l11']),
    _list('later', '待整理', const []),
  ];

  late final _pcPlaylists = [
    _list('pc-jazz', '书房爵士', ['p1', 'p2', 'p4', 'p5']),
    _list('pc-cn', '华语老歌', ['p3', 'p6', 'p10', 'p7', 'p8']),
  ];

  late final HomeFeed homeFeed = HomeFeed(
    mixes: [
      HomeMix(
        source: SourceKind.pc,
        kicker: '续听 · 来自 MyGO',
        title: 'Weird Fishes',
        subtitle: 'Radiohead · 2:41 / 5:18',
        cover: track('l14').cover,
        resume: ResumePoint(
          track('l14'),
          const Duration(minutes: 2, seconds: 41),
        ),
      ),
      const HomeMix(
        kicker: '每日更新',
        title: '今日 30 首',
        subtitle: '从你本周常听里挑选',
        cover: CoverArt(56),
      ),
      const HomeMix(
        kicker: '本机',
        title: 'Hi-Res 精选',
        subtitle: '186 首 · 24 bit 以上',
        cover: CoverArt(65),
      ),
    ],
    samplePcTrack: track('l12'),
    recentAlbums: [
      _album('l14'),
      _album('l3'),
      _album('l11'),
      _album('l12'),
      _album('l9'),
    ],
    pcAlbums: [
      _album('p4'),
      _album('p8'),
      _album('p2'),
      _album('p6'),
      _album('p5'),
    ],
    frequent: [
      FrequentPlay(track('l8'), track('l8').playCount),
      FrequentPlay(track('l13'), track('l13').playCount),
      FrequentPlay(track('l6'), track('l6').playCount),
      FrequentPlay(track('l2'), track('l2').playCount),
    ],
    queue: local,
    artists: [
      FeedArtist('赵雷', track('l8').cover, 41),
      FeedArtist('Radiohead', track('l14').cover, 28),
      FeedArtist('Pink Floyd', track('l13').cover, 19),
      FeedArtist('刘若英', track('l6').cover, 12),
      FeedArtist('Queen', track('l2').cover, 9),
      FeedArtist('宋冬野', track('l1').cover, 7),
    ],
    forgotten: [_album('l1'), _album('l2'), _album('l6'), _album('l4')],
    week: const ListeningWeek(
      minutes: [48, 72, 35, 96, 64, 128, 49],
      tracks: 108,
      previousMinutes: 418,
    ),
    playlists: [
      FeedPlaylist('深夜开车', 32, [
        track('l14').cover,
        track('l13').cover,
        track('l6').cover,
        track('l2').cover,
      ]),
      FeedPlaylist('民谣与城市', 48, [
        track('l8').cover,
        track('l3').cover,
        track('l1').cover,
        track('l6').cover,
      ]),
      FeedPlaylist('Hi-Res 试音', 21, [
        track('l11').cover,
        track('l12').cover,
        track('l9').cover,
        track('l14').cover,
      ]),
      FeedPlaylist('跑步', 56, [
        track('l2').cover,
        track('l4').cover,
        track('l13').cover,
        track('l8').cover,
      ]),
      FeedPlaylist('我喜欢', 87, [
        track('l8').cover,
        track('l6').cover,
        track('l14').cover,
        track('l1').cover,
      ]),
      FeedPlaylist('雨天', 19, [
        track('l9').cover,
        track('l13').cover,
        track('l3').cover,
        track('l11').cover,
      ]),
    ],
    decades: [
      FeedDecade('70 年代', 186, track('l13').cover),
      FeedDecade('80 年代', 142, track('l2').cover),
      FeedDecade('90 年代', 418, track('l14').cover),
      FeedDecade('00 年代', 632, track('l6').cover),
      FeedDecade('10 年代', 790, track('l8').cover),
    ],
    qualityCounts: const {
      QualityTier.hiRes: 186,
      QualityTier.dsd: 24,
      QualityTier.lossless: 1904,
      QualityTier.lossy: 304,
    },
  );
}
