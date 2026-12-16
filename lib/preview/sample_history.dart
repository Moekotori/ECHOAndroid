import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';

/// 样例听歌记录：固定的曲目与时长，各时段按比例放大，方便预览排行榜和图表。
final class SampleListeningHistory implements ListeningHistorySource {
  SampleListeningHistory({DateTime? now}) : _now = now ?? DateTime.now();
  final DateTime _now;

  static const _tracks = [
    ('南方姑娘', '赵雷', '赵小雷'),
    ('安河桥', '宋冬野', '安和桥北'),
    ('夜航星', '不才', '夜航星'),
    ('成都', '赵雷', '无法长大'),
    ('光年之外', 'G.E.M. 邓紫棋', '光年之外'),
    ('Bohemian Rhapsody', 'Queen', 'A Night at the Opera'),
    ('后来', '刘若英', '我等你'),
    ('Clair de Lune', 'Debussy', 'Suite bergamasque'),
    ('Hotel California', 'Eagles', 'Hotel California'),
    ('Karma Police', 'Radiohead', 'OK Computer'),
    ('Idioteque', 'Radiohead', 'Kid A'),
    ('So What', 'Miles Davis', 'Kind of Blue'),
  ];
  static const _plays = [64, 51, 43, 37, 31, 26, 22, 19, 16, 13, 11, 9];

  static double _scale(ListeningRange r) => switch (r) {
    ListeningRange.week => 1,
    ListeningRange.month => 4,
    ListeningRange.year => 40,
    ListeningRange.all => 100,
  };

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<ListeningReport> report(ListeningRange range) async {
    final s = _scale(range);
    final today = DateTime(_now.year, _now.month, _now.day);
    final buckets = switch (range) {
      ListeningRange.week => [
        for (var i = 6; i >= 0; i--)
          ListeningBucket(
            today.subtract(Duration(days: i)),
            const [42, 88, 61, 0, 120, 96, 85][6 - i] * 60000,
          ),
      ],
      ListeningRange.month => [
        for (var i = 29; i >= 0; i--)
          ListeningBucket(
            today.subtract(Duration(days: i)),
            ((40 + 60 * math.sin(i * 1.7).abs() + (i % 7 == 1 ? 40 : 0)) *
                    60000)
                .round(),
          ),
      ],
      ListeningRange.year => [
        for (var i = 11; i >= 0; i--)
          ListeningBucket(
            DateTime(today.year, today.month - i),
            const [
                  1200,
                  1500,
                  1800,
                  1650,
                  2100,
                  1900,
                  2300,
                  2500,
                  2000,
                  2200,
                  2400,
                  2210,
                ][11 - i] *
                60000,
          ),
      ],
      ListeningRange.all => [
        for (var y = today.year - 3; y <= today.year; y++)
          ListeningBucket(
            DateTime(y),
            const [9000, 18000, 24000, 10200][y - today.year + 3] * 60000,
          ),
      ],
    };
    final total = buckets.fold(0, (a, b) => a + b.listenedMs);
    return ListeningReport(
      range: range,
      listenedMs: total,
      plays: (108 * s).round(),
      tracks: (64 * math.sqrt(s)).round(),
      artists: (23 * math.sqrt(s)).round(),
      activeDays: switch (range) {
        ListeningRange.week => 6,
        ListeningRange.month => 24,
        ListeningRange.year => 281,
        ListeningRange.all => 702,
      },
      previousListenedMs: switch (range) {
        ListeningRange.week => (total / 1.18).round(),
        ListeningRange.month => (total / .93).round(),
        ListeningRange.year => (total / 1.32).round(),
        ListeningRange.all => null,
      },
      buckets: buckets,
      playsByHour: const [
        2, 1, 1, 0, 0, 0, 1, 3, 6, 5, 4, 4, //
        5, 4, 3, 3, 4, 6, 8, 10, 13, 16, 18, 11,
      ],
      longestSessionMs: 134 * 60000,
      longestSessionStart: today.subtract(const Duration(days: 2, hours: -21)),
      newTracks: (14 * math.sqrt(s)).round(),
      completed: (88 * s).round(),
      completable: (108 * s).round(),
      mostSkipped: 'Idioteque',
      recent: [
        for (final (i, (title, artist, mins, source, partial)) in const [
          ('南方姑娘', '赵雷', 2, null, false),
          ('夜航星', '不才', 7, null, false),
          ('Karma Police', 'Radiohead', 13, 'navidrome', true),
          ('Clair de Lune', 'Debussy', 44, null, false),
          ('光年之外', 'G.E.M. 邓紫棋', 60 * 22 + 30, null, false),
          ('后来', '刘若英', 60 * 22 + 35, 'smb', false),
          ('Hotel California', 'Eagles', 60 * 22 + 53, null, false),
        ].indexed)
          ListeningEvent(
            id: i,
            trackId: 'sample-$title',
            title: title,
            artist: artist,
            playedAt: _now.subtract(Duration(minutes: mins)),
            listenedMs: partial ? 130000 : 240000,
            durationMs: 240000,
            source: source,
          ),
      ],
    );
  }

  @override
  Future<ListeningRanking> ranking(
    ListeningRange range,
    ListeningRankKind kind, {
    ListeningRankOrder order = ListeningRankOrder.plays,
    int limit = 10,
  }) async {
    final s = _scale(range);
    const previous = [1, 4, null, 3, 8, 7, 3, null, 9, 12, 10, 11];
    final seen = <String>{};
    final entries = <ListeningRankEntry>[];
    for (final (i, (title, artist, album)) in _tracks.indexed) {
      final (key, name, sub) = switch (kind) {
        ListeningRankKind.tracks => (title, title, '$artist · $album'),
        ListeningRankKind.artists => (artist, artist, ''),
        ListeningRankKind.albums => (album, album, artist),
      };
      if (!seen.add(key)) continue;
      final plays = (_plays[i] * s).round();
      entries.add(
        ListeningRankEntry(
          key: key,
          title: name,
          subtitle: sub,
          coverTrackId: null,
          plays: plays,
          listenedMs: (plays * (3.6 + (i * 7 % 5) / 3) * 60000).round(),
          tracks: kind == ListeningRankKind.tracks ? 1 : 4 + i % 9,
          previousRank: range == ListeningRange.all ? null : previous[i],
        ),
      );
    }
    if (order == ListeningRankOrder.time) {
      entries.sort((a, b) => b.listenedMs.compareTo(a.listenedMs));
    }
    return ListeningRanking(
      entries: entries.take(limit).toList(),
      compared: range != ListeningRange.all,
    );
  }
}
