import 'package:flutter/services.dart';

import 'local_collections.dart';
import 'local_music_models.dart';

/// 听歌记录的统计范围，都以今天为最后一天往前滚动。
enum ListeningRange {
  week(7),
  month(30),
  year(365),
  all(null);

  const ListeningRange(this.days);

  /// 覆盖的天数；[all] 为全部历史。
  final int? days;
}

enum ListeningRankKind { tracks, artists, albums }

enum ListeningRankOrder { plays, time }

/// 排行榜的一项。[coverTrackId] 是代表这一项的曲目，用来取封面。
final class ListeningRankEntry {
  const ListeningRankEntry({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.coverTrackId,
    required this.plays,
    required this.listenedMs,
    required this.tracks,
    this.previousRank,
  });

  ListeningRankEntry.fromMap(Map<Object?, Object?> m)
    : key = m['key']! as String,
      title = m['title']! as String,
      subtitle = (m['subtitle'] as String?) ?? '',
      coverTrackId = m['coverTrackId'] as String?,
      plays = m['plays']! as int,
      listenedMs = (m['listenedMs']! as num).toInt(),
      tracks = (m['tracks'] as int?) ?? 1,
      previousRank = m['previousRank'] as int?;

  /// 同一张榜内唯一：曲目是 trackId，专辑与艺人是规范化后的名字。
  final String key;
  final String title, subtitle;
  final String? coverTrackId;
  final int plays, listenedMs;

  /// 这一项包含的不同曲目数（艺人、专辑有意义）。
  final int tracks;

  /// 上一个同长时段里的名次（从 1 开始）；上一时段没上榜时为 null。
  final int? previousRank;
}

/// 一段排行：[compared] 为假时（全部历史）不显示名次变化。
final class ListeningRanking {
  const ListeningRanking({required this.entries, required this.compared});

  ListeningRanking.fromMap(Map<Object?, Object?> m)
    : entries = [
        for (final e in m['entries']! as List<Object?>)
          ListeningRankEntry.fromMap(e! as Map<Object?, Object?>),
      ],
      compared = m['compared'] == true;

  final List<ListeningRankEntry> entries;
  final bool compared;
}

/// 柱状图的一根：按天（近 7 / 30 天）、按月（近一年）或按年（全部）。
final class ListeningBucket {
  const ListeningBucket(this.start, this.listenedMs);
  final DateTime start;
  final int listenedMs;
}

/// 最近一次播放。
final class ListeningEvent {
  const ListeningEvent({
    required this.id,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.playedAt,
    required this.listenedMs,
    required this.durationMs,
    this.source,
  });

  ListeningEvent.fromMap(Map<Object?, Object?> m)
    : id = (m['id']! as num).toInt(),
      trackId = m['trackId']! as String,
      title = m['title']! as String,
      artist = (m['artist'] as String?) ?? '',
      playedAt = DateTime.fromMillisecondsSinceEpoch(
        (m['playedAt']! as num).toInt(),
      ),
      listenedMs = (m['listenedMs']! as num).toInt(),
      durationMs = (m['durationMs']! as num).toInt(),
      source = m['source'] as String?;

  final int id;
  final String trackId, title, artist;
  final DateTime playedAt;
  final int listenedMs, durationMs;

  /// 曲库来源，例如 mediastore、navidrome、smb。
  final String? source;

  /// 听了不到八成算没听完。
  bool get partial => durationMs > 0 && listenedMs < durationMs * .8;
}

/// 一个时段的听歌总览。
final class ListeningReport {
  const ListeningReport({
    required this.range,
    required this.listenedMs,
    required this.plays,
    required this.tracks,
    required this.artists,
    required this.activeDays,
    required this.previousListenedMs,
    required this.buckets,
    required this.playsByHour,
    required this.longestSessionMs,
    required this.longestSessionStart,
    required this.newTracks,
    required this.completed,
    required this.completable,
    required this.mostSkipped,
    required this.recent,
  });

  ListeningReport.fromMap(this.range, Map<Object?, Object?> m)
    : listenedMs = (m['listenedMs']! as num).toInt(),
      plays = m['plays']! as int,
      tracks = m['tracks']! as int,
      artists = m['artists']! as int,
      activeDays = m['activeDays']! as int,
      previousListenedMs = (m['previousListenedMs'] as num?)?.toInt(),
      buckets = [
        for (final b in m['buckets']! as List<Object?>)
          ListeningBucket(
            DateTime.fromMillisecondsSinceEpoch(
              ((b! as Map<Object?, Object?>)['start']! as num).toInt(),
            ),
            ((b as Map<Object?, Object?>)['listenedMs']! as num).toInt(),
          ),
      ],
      playsByHour = [
        for (final h in m['playsByHour']! as List<Object?>) h! as int,
      ],
      longestSessionMs = (m['longestSessionMs']! as num).toInt(),
      longestSessionStart = switch (m['longestSessionStart']) {
        final num t => DateTime.fromMillisecondsSinceEpoch(t.toInt()),
        _ => null,
      },
      newTracks = m['newTracks']! as int,
      completed = m['completed']! as int,
      completable = m['completable']! as int,
      mostSkipped = m['mostSkipped'] as String?,
      recent = [
        for (final e in m['recent']! as List<Object?>)
          ListeningEvent.fromMap(e! as Map<Object?, Object?>),
      ];

  final ListeningRange range;
  final int listenedMs, plays, tracks, artists, activeDays;

  /// 上一个同长时段的总时长；全部历史没有可比的时段，为 null。
  final int? previousListenedMs;
  final List<ListeningBucket> buckets;

  /// 24 项，下标是本地时间的小时。
  final List<int> playsByHour;
  final int longestSessionMs;
  final DateTime? longestSessionStart;

  /// 这一时段里第一次播放的曲目数。
  final int newTracks;

  /// 听完（八成以上）的次数，与有时长可比的次数。
  final int completed, completable;
  final String? mostSkipped;

  /// 最近的播放，不受时段限制，最新的在前。
  final List<ListeningEvent> recent;

  bool get isEmpty => plays == 0 && recent.isEmpty;
}

/// 听歌记录的数据来源。Android 读 Room 播放历史，样例与网页用内置数据。
abstract interface class ListeningHistorySource {
  Future<ListeningReport> report(ListeningRange range);

  Future<ListeningRanking> ranking(
    ListeningRange range,
    ListeningRankKind kind, {
    ListeningRankOrder order = ListeningRankOrder.plays,
    int limit = 10,
  });

  /// 有新的播放记录写入时触发，页面据此刷新。
  Stream<void> get changes;
}

/// Android：经曲库通道向原生查询。
typedef MonthlyListeningRecap = ({
  DateTime start,
  int plays,
  int listenedMs,
  int tracks,
  int artists,
  String? topTitle,
  String? topArtist,
});

final class DeviceListeningHistory implements ListeningHistorySource {
  const DeviceListeningHistory();
  static const _methods = MethodChannel('app.echo.platform/library');

  Future<List<ListeningEvent>> events({
    required ListeningRange range,
    required String query,
    ListeningEvent? before,
  }) async {
    final rows = await _methods.invokeListMethod<Map<Object?, Object?>>(
      'listeningEvents',
      {
        'range': range.name,
        'query': query,
        if (before != null) ...{
          'beforeTime': before.playedAt.millisecondsSinceEpoch,
          'beforeId': before.id,
        },
      },
    );
    return rows!.map(ListeningEvent.fromMap).toList();
  }

  Future<LocalMusicTrack?> eventTrack(String id) async {
    final row = await _methods.invokeMapMethod<Object?, Object?>(
      'listeningEventTrack',
      {'id': id},
    );
    return row == null ? null : LocalMusicTrack.fromMap(row);
  }

  Future<void> deleteEvent(int id) =>
      _methods.invokeMethod<void>('deleteListeningEvent', {'id': id});

  Future<void> clearEvents() =>
      _methods.invokeMethod<void>('clearListeningEvents');

  Future<int> pruneEvents() async =>
      (await _methods.invokeMethod<int>('pruneListeningEvents'))!;

  Future<int?> exportEvents(ListeningRange range, String query, String title) =>
      _methods.invokeMethod<int>('exportListeningEvents', {
        'range': range.name,
        'query': query,
        'title': title,
      });

  Future<MonthlyListeningRecap> monthlyRecap(int monthsAgo) async {
    final row = (await _methods.invokeMapMethod<String, Object?>(
      'monthlyListeningRecap',
      {'monthsAgo': monthsAgo},
    ))!;
    return (
      start: DateTime.fromMillisecondsSinceEpoch(row['start'] as int),
      plays: row['plays'] as int,
      listenedMs: row['listenedMs'] as int,
      tracks: row['tracks'] as int,
      artists: row['artists'] as int,
      topTitle: row['topTitle'] as String?,
      topArtist: row['topArtist'] as String?,
    );
  }

  @override
  Future<ListeningReport> report(ListeningRange range) async =>
      ListeningReport.fromMap(
        range,
        (await _methods.invokeMapMethod<Object?, Object?>('listeningReport', {
          'range': range.name,
        }))!,
      );

  @override
  Future<ListeningRanking> ranking(
    ListeningRange range,
    ListeningRankKind kind, {
    ListeningRankOrder order = ListeningRankOrder.plays,
    int limit = 10,
  }) async => ListeningRanking.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('listeningRanking', {
      'range': range.name,
      'kind': kind.name,
      'order': order.name,
      'limit': limit,
    }))!,
  );

  /// 与首页共用同一个原生变更流（播放记录表变动时也会触发）。
  @override
  Stream<void> get changes => LocalCollections.homeChanges;
}
