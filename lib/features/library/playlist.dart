import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import 'track.dart';

/// 歌单。曲目按用户排列的顺序保存；封面取前四首的封面拼贴。
@immutable
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.tracks,
    this.note = '',
    this.favorites = false,
  });

  final String id, name;
  final List<Track> tracks;

  /// 用户写的简介，可为空。
  final String note;

  /// 「我喜欢」这类由收藏自动生成的歌单，排在最前且不可删除。
  final bool favorites;

  Duration get duration => tracks.fold(Duration.zero, (s, t) => s + t.duration);

  List<CoverArt> get covers {
    final seen = <CoverArt>[];
    for (final t in tracks) {
      if (!seen.contains(t.cover)) seen.add(t.cover);
      if (seen.length == 4) break;
    }
    return seen;
  }

  @override
  bool operator ==(Object other) => other is Playlist && other.id == id;
  @override
  int get hashCode => id.hashCode;
}
