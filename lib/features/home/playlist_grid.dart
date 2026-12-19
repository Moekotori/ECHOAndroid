import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/pressable.dart';
import 'home_feed.dart';
import '../../l10n/localization.dart';
import '../../design/glass.dart';

/// 「我的歌单」：两列紧凑卡片，左侧 2×2 拼贴封面，右侧名字和首数。
class PlaylistGrid extends StatelessWidget {
  const PlaylistGrid({super.key, required this.playlists, required this.onTap});
  final List<FeedPlaylist> playlists;
  final ValueChanged<FeedPlaylist> onTap;

  @override
  Widget build(BuildContext context) {
    final items = playlists.take(6).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i += 2)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
              child: Row(
                children: [
                  Expanded(child: _Tile(items[i], onTap)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: i + 1 < items.length
                        ? _Tile(items[i + 1], onTap)
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.list, this.onTap);
  final FeedPlaylist list;
  final ValueChanged<FeedPlaylist> onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .97,
      semanticLabel: context.l10n.playlistSemantics(list.name, list.count),
      onTap: () => onTap(list),
      child: GlassCard(
        height: 64,
        padding: const EdgeInsets.all(6),
        radius: 14,
        child: Row(
          children: [
            SizedBox.square(
              dimension: 52,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: _Mosaic(list.covers, fallback: c.surfaceHigh),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    list.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 19 / 14,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.l10n.trackCount(list.count),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.fg3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Mosaic extends StatelessWidget {
  const _Mosaic(this.covers, {required this.fallback});
  final List<CoverArt> covers;
  final Color fallback;

  @override
  Widget build(BuildContext context) {
    if (covers.isEmpty) return ColoredBox(color: fallback);
    CoverArt at(int i) => covers[i % covers.length];
    return Column(
      children: [
        for (final row in const [0, 2])
          Expanded(
            child: Row(
              children: [
                for (final col in const [0, 1])
                  Expanded(
                    child: CoverImage(at(row + col), radius: 0, border: false),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
