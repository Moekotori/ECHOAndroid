import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

final class BroadcastStation {
  const BroadcastStation({
    required this.id,
    required this.name,
    required this.url,
    this.genre = '',
    this.codec,
    this.artwork,
    this.favorite = false,
  });

  factory BroadcastStation._fromMap(Map<Object?, Object?> data) =>
      BroadcastStation(
        id: data['id'] as String,
        name: data['name'] as String,
        url: data['url'] as String,
        genre: data['genre'] as String,
        codec: data['codec'] as String?,
        artwork: data['artwork'] as String?,
        favorite: data['favorite'] as bool,
      );

  final String id, name, url, genre;
  final String? codec, artwork;
  final bool favorite;

  String get mediaId => 'radio:$id';

  Map<String, Object?> _toMap() => {
    'id': id,
    'name': name,
    'url': url,
    'genre': genre,
    'codec': codec,
    'artwork': artwork,
  };
}

final class PodcastFeed {
  const PodcastFeed({
    required this.id,
    required this.title,
    this.author = '',
    this.artwork,
    this.url = '',
  });

  PodcastFeed._fromMap(Map<Object?, Object?> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      author = data['author'] as String,
      artwork = data['artwork'] as String?,
      url = data['url'] as String? ?? '';

  final String id, title, author;
  final String? artwork;

  /// 订阅的 RSS 地址，用来在播客目录里认出已订阅的节目。
  final String url;
}

/// 播客目录（Apple Podcasts 公开目录）里的一个节目：用 [feedUrl] 订阅。
final class PodcastDirectoryShow {
  const PodcastDirectoryShow({
    required this.id,
    required this.title,
    required this.feedUrl,
    this.author = '',
    this.artwork,
    this.genre = '',
  });

  PodcastDirectoryShow._fromMap(Map<Object?, Object?> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      feedUrl = data['feedUrl'] as String,
      author = data['author'] as String? ?? '',
      artwork = _nonEmpty(data['artwork']),
      genre = data['genre'] as String? ?? '';

  final String id, title, feedUrl, author, genre;
  final String? artwork;
}

final class PodcastEpisode {
  const PodcastEpisode({
    required this.id,
    required this.title,
    this.published,
    this.duration = Duration.zero,
    this.position = Duration.zero,
    this.played = false,
    this.description = '',
    this.artwork,
    this.website,
  });

  PodcastEpisode._fromMap(Map<Object?, Object?> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      published = (data['publishedMs'] as int) > 0
          ? DateTime.fromMillisecondsSinceEpoch(data['publishedMs'] as int)
          : null,
      duration = Duration(milliseconds: data['durationMs'] as int),
      position = Duration(milliseconds: data['positionMs'] as int),
      played = data['played'] as bool,
      description = (data['description'] as String?)?.trim() ?? '',
      artwork = _nonEmpty(data['artwork']),
      website = _nonEmpty(data['website']);

  final String id, title;
  final DateTime? published;
  final Duration duration, position;
  final bool played;

  /// 节目单里的单集介绍，已转为纯文本；没有时为空串。
  final String description;

  /// 单集自己的封面和网页；没有时为空，界面退回节目封面。
  final String? artwork, website;
}

String? _nonEmpty(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

final class PodcastEpisodePage {
  const PodcastEpisodePage(this.episodes, this.hasNext);

  final List<PodcastEpisode> episodes;
  final bool hasNext;
}

/// 电台目录的一页：按收听热度排序，[hasNext] 表示还有下一页。
final class RadioDirectoryPage {
  const RadioDirectoryPage(this.stations, this.hasNext);

  final List<BroadcastStation> stations;
  final bool hasNext;
}

abstract interface class BroadcastLibrary {
  static BroadcastLibrary? get device =>
      !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)
      ? const _NativeBroadcastLibrary()
      : null;

  Future<List<BroadcastStation>> stations();
  Future<List<BroadcastStation>> searchRadio(String query);

  /// 按分类标签或两位国家代码浏览电台目录；都为空时是全球热门。每页 20 个。
  Future<RadioDirectoryPage> browseRadio({
    String tag = '',
    String countryCode = '',
    int page = 0,
  });
  Future<List<BroadcastStation>> addStation(String name, String url);
  Future<List<BroadcastStation>> favoriteStation(BroadcastStation station);
  Future<List<BroadcastStation>> deleteStation(String id);

  /// [artwork] 是锁屏和通知用的封面字节（电台没有可下载封面地址时由界面给出）。
  Future<void> playRadio(BroadcastStation station, {Uint8List? artwork});

  Future<List<PodcastFeed>> feeds();

  /// 播客目录的热门榜：[genre] 是 Apple Podcasts 分类 ID，空串为总榜；[country] 是两位地区代码。
  Future<List<PodcastDirectoryShow>> topPodcasts({
    String genre = '',
    String country = 'cn',
  });

  /// 在播客目录里按名字搜索节目。
  Future<List<PodcastDirectoryShow>> searchPodcasts(
    String term, {
    String country = 'cn',
  });
  Future<PodcastFeed> subscribe(String url);
  Future<PodcastFeed> refreshFeed(String id);
  Future<void> unfollow(String id);
  Future<PodcastEpisodePage> episodes(String id, {String query, int page});
  Future<PodcastEpisode?> continueEpisode(String id);
  Future<void> playEpisode(String id, {bool restart});
  Future<void> markPlayed(String id, bool played);
  Stream<void> get podcastProgress;
}

/// Why a podcast subscription failed, as the platform reports it.
enum PodcastSubscribeFailure {
  /// Not an address at all.
  invalidAddress,

  /// A page link (Apple Podcasts without a feed, Xiaoyuzhou) with no public RSS behind it.
  noPublicFeed,
  timeout,
  network,

  /// The feed server answered with an error status or redirected too often.
  server,

  /// The address answered with something other than an RSS 2.0 feed, such as a web page.
  notFeed,
  noEpisodes,
  tooLarge,

  /// The subscription cap is reached.
  limit;

  static const _codes = {
    'podcastInvalidAddress': invalidAddress,
    'podcastNoPublicFeed': noPublicFeed,
    'podcastTimeout': timeout,
    'podcastNetwork': network,
    'podcastHttp': server,
    'podcastNotFeed': notFeed,
    'podcastNoEpisodes': noEpisodes,
    'podcastTooLarge': tooLarge,
    'podcastLimit': limit,
  };
}

final class PodcastSubscribeException implements Exception {
  const PodcastSubscribeException(this.failure);

  final PodcastSubscribeFailure failure;

  @override
  String toString() => 'PodcastSubscribeException(${failure.name})';
}

final class _NativeBroadcastLibrary implements BroadcastLibrary {
  const _NativeBroadcastLibrary();

  static const _library = MethodChannel('app.echo.platform/broadcast');
  static const _playback = MethodChannel('app.echo.platform/playback');
  static final _progress = const EventChannel(
    'app.echo.platform/broadcast/progress',
  ).receiveBroadcastStream().map<void>((_) {});

  @override
  Stream<void> get podcastProgress => _progress;

  Future<List<BroadcastStation>> _stations(
    String method, [
    Map<String, Object?>? args,
  ]) async => (await _library.invokeListMethod<Map<Object?, Object?>>(
    method,
    args,
  ))!.map(BroadcastStation._fromMap).toList();

  @override
  Future<List<BroadcastStation>> stations() => _stations('stations');

  @override
  Future<List<BroadcastStation>> searchRadio(String query) =>
      _stations('searchRadio', {'query': query});

  @override
  Future<RadioDirectoryPage> browseRadio({
    String tag = '',
    String countryCode = '',
    int page = 0,
  }) async {
    final data = (await _library.invokeMapMethod<String, Object?>(
      'browseRadio',
      {'tag': tag, 'countryCode': countryCode, 'page': page},
    ))!;
    return RadioDirectoryPage(
      (data['stations']! as List)
          .cast<Map<Object?, Object?>>()
          .map(BroadcastStation._fromMap)
          .toList(),
      data['hasNext']! as bool,
    );
  }

  @override
  Future<List<BroadcastStation>> addStation(String name, String url) =>
      _stations('addStation', {'name': name, 'url': url});

  @override
  Future<List<BroadcastStation>> favoriteStation(BroadcastStation station) =>
      _stations('favoriteStation', station._toMap());

  @override
  Future<List<BroadcastStation>> deleteStation(String id) =>
      _stations('deleteStation', {'id': id});

  @override
  Future<void> playRadio(BroadcastStation station, {Uint8List? artwork}) =>
      _playback.invokeMethod<void>('playRadio', {
        ...station._toMap(),
        'artworkBytes': ?artwork,
      });

  @override
  Future<List<PodcastFeed>> feeds() async =>
      (await _library.invokeListMethod<Map<Object?, Object?>>(
        'feeds',
      ))!.map(PodcastFeed._fromMap).toList();

  Future<List<PodcastDirectoryShow>> _shows(
    String method,
    Map<String, Object?> args,
  ) async => (await _library.invokeListMethod<Map<Object?, Object?>>(
    method,
    args,
  ))!.map(PodcastDirectoryShow._fromMap).toList();

  @override
  Future<List<PodcastDirectoryShow>> topPodcasts({
    String genre = '',
    String country = 'cn',
  }) => _shows('topPodcasts', {'genre': genre, 'country': country});

  @override
  Future<List<PodcastDirectoryShow>> searchPodcasts(
    String term, {
    String country = 'cn',
  }) => _shows('searchPodcasts', {'term': term, 'country': country});

  @override
  Future<PodcastFeed> subscribe(String url) async {
    try {
      return PodcastFeed._fromMap(
        (await _library.invokeMapMethod('subscribe', {'url': url}))!,
      );
    } on PlatformException catch (error) {
      final failure = PodcastSubscribeFailure._codes[error.code];
      if (failure == null) rethrow;
      throw PodcastSubscribeException(failure);
    }
  }

  @override
  Future<PodcastFeed> refreshFeed(String id) async => PodcastFeed._fromMap(
    (await _library.invokeMapMethod('refreshFeed', {'id': id}))!,
  );

  @override
  Future<void> unfollow(String id) =>
      _library.invokeMethod<void>('unfollow', {'id': id});

  @override
  Future<PodcastEpisodePage> episodes(
    String id, {
    String query = '',
    int page = 0,
  }) async {
    final data = (await _library.invokeMapMethod('episodes', {
      'id': id,
      'query': query,
      'page': page,
    }))!;
    final episodes = (data['episodes'] as List<Object?>)
        .cast<Map<Object?, Object?>>()
        .map(PodcastEpisode._fromMap)
        .toList();
    return PodcastEpisodePage(episodes, data['hasNext'] as bool);
  }

  @override
  Future<PodcastEpisode?> continueEpisode(String id) async {
    final data = await _library.invokeMapMethod('continueEpisode', {'id': id});
    return data == null ? null : PodcastEpisode._fromMap(data);
  }

  @override
  Future<void> playEpisode(String id, {bool restart = false}) => _playback
      .invokeMethod<void>('playEpisode', {'id': id, 'restart': restart});

  @override
  Future<void> markPlayed(String id, bool played) =>
      _library.invokeMethod<void>('markPlayed', {'id': id, 'played': played});
}
