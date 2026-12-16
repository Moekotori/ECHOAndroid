import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../library/track.dart';

/// 首页横向大卡片。[resume] 不为空时是「续听」，点击从断点继续。
@immutable
class HomeMix {
  const HomeMix({
    required this.kicker,
    required this.title,
    required this.subtitle,
    required this.cover,
    this.source = SourceKind.device,
    this.resume,
  });
  final String kicker, title, subtitle;
  final CoverArt cover;
  final SourceKind source;
  final ResumePoint? resume;
}

@immutable
class ResumePoint {
  const ResumePoint(this.track, this.at);
  final Track track;
  final Duration at;
  double get fraction => at.inMilliseconds / track.duration.inMilliseconds;
}

@immutable
class FrequentPlay {
  const FrequentPlay(this.track, this.count);
  final Track track;
  final int count;
}

/// 首页「常听的艺人」一项。[cover] 取该艺人常听专辑的封面。
@immutable
class FeedArtist {
  const FeedArtist(this.name, this.cover, this.plays);
  final String name;
  final CoverArt cover;
  final int plays;
}

/// 近 7 天每天的听歌分钟数（最早一天在前，最后一项是今天），
/// 以及再往前 7 天的总分钟数，用于对比。
@immutable
class ListeningWeek {
  const ListeningWeek({
    required this.minutes,
    required this.tracks,
    required this.previousMinutes,
  });
  final List<int> minutes;
  final int tracks, previousMinutes;
  int get total => minutes.fold(0, (a, b) => a + b);
}

@immutable
class FeedPlaylist {
  const FeedPlaylist(this.name, this.count, this.covers);
  final String name;
  final int count;

  /// 拼成 2×2 封面的前四张；不足四张时重复使用。
  final List<CoverArt> covers;
}

/// 按发行年代浏览的一项，例如「90 年代」。
@immutable
class FeedDecade {
  const FeedDecade(this.label, this.count, this.cover);
  final String label;
  final int count;
  final CoverArt cover;
}

@immutable
class HomeFeed {
  const HomeFeed({
    required this.mixes,
    required this.samplePcTrack,
    required this.recentAlbums,
    required this.pcAlbums,
    required this.frequent,
    required this.queue,
    this.artists = const [],
    this.forgotten = const [],
    this.qualityCounts = const {},
    this.week,
    this.playlists = const [],
    this.decades = const [],
  });
  final List<HomeMix> mixes;
  final Track? samplePcTrack;
  final List<Album> recentAlbums, pcAlbums;
  final List<FrequentPlay> frequent;

  /// 从首页点歌时使用的播放队列。
  final List<Track> queue;

  /// 本周播放次数最多的艺人。
  final List<FeedArtist> artists;

  /// 以前常听、最近一个多月没放过的专辑。
  final List<Album> forgotten;

  /// 本机曲库按音质分档的曲目数。为空时不显示该分区。
  final Map<QualityTier, int> qualityCounts;

  /// 近 7 天听歌统计。没有播放历史时为空，首页不显示问候下的摘要和统计卡。
  final ListeningWeek? week;

  final List<FeedPlaylist> playlists;
  final List<FeedDecade> decades;
}
