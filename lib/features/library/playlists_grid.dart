import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../design/sort_motion.dart';
import '../../design/stagger.dart';
import 'playlist.dart';
import 'playlist_cover.dart';
import '../../l10n/localization.dart';

/// 曲库「歌单」标签：两列大封面网格，能新建的来源首格是新建歌单。
class PlaylistsGrid extends StatelessWidget {
  const PlaylistsGrid({
    super.key,
    required this.playlists,
    required this.entrance,
    this.sortMotion,
    required this.nowPlaying,
    required this.onOpen,
    this.onCreate,
    this.onHold,
  });

  final List<Playlist> playlists;
  final Animation<double> entrance;

  /// 换排序或筛选时歌单滑到新位置；为空时直接换。
  final SortMotion? sortMotion;

  /// 正在播放的曲目所在的歌单，标题染强调色。
  final bool Function(Playlist) nowPlaying;
  final void Function(Playlist list, Object heroTag) onOpen;

  /// 为空时不显示新建格，例如只读的电脑歌单。
  final VoidCallback? onCreate;

  /// 长按某个歌单时的操作；返回 null 表示这个歌单没有可做的操作。
  final VoidCallback? Function(Playlist list)? onHold;

  static Object heroTagOf(Playlist list) => ('playlist-grid', list.id);

  static const _gap = 14.0;
  static const _title = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w600,
    letterSpacing: -.1,
  );
  static const _count = TextStyle(fontSize: 12);

  /// 封面下两行文字的实际高度。随字体、系统字号变化，不能用固定宽高比估。
  static double _captionHeight(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: context.l10n.playlist, style: base.merge(style)),
        locale: Localizations.localeOf(context),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final h = painter.height;
      painter.dispose();
      return h;
    }

    return 8 + line(_title) + 1 + line(_count) + 2;
  }

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final columns = useLandscapeLayout(context)
            ? coverGridColumns(width, _gap, 2)
            : 2;
        final create = onCreate;
        final lead = create == null ? 0 : 1;
        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 18,
            crossAxisSpacing: _gap,
            mainAxisExtent:
                (width - _gap * (columns - 1)) / columns +
                _captionHeight(context),
          ),
          delegate: SliverChildBuilderDelegate((context, i) {
            final tile = i < lead
                ? _CreateTile(onTap: create!)
                : _PlaylistTile(
                    list: playlists[i - lead],
                    active: nowPlaying(playlists[i - lead]),
                    onHold: onHold?.call(playlists[i - lead]),
                    onTap: () => onOpen(
                      playlists[i - lead],
                      heroTagOf(playlists[i - lead]),
                    ),
                  );
            final motion = sortMotion;
            return ListEntrance(
              controller: entrance,
              index: i,
              child: motion == null
                  ? tile
                  : SortSlot(
                      motion: motion,
                      id: i < lead ? #create : playlists[i - lead].id,
                      child: tile,
                    ),
            );
          }, childCount: playlists.length + lead),
        );
      },
    ),
  );
}

class _PlaylistTile extends StatelessWidget {
  const _PlaylistTile({
    required this.list,
    required this.active,
    required this.onTap,
    this.onHold,
  });
  final Playlist list;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final count = list.tracks.length;
    return Pressable(
      scale: .97,
      semanticLabel: context.l10n.playlistSemantics(list.name, count),
      onTap: onTap,
      onLongPress: onHold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Hero(
            tag: PlaylistsGrid.heroTagOf(list),
            child: PlaylistCover(
              covers: list.covers,
              favorites: list.favorites,
              radius: 14,
            ),
          ),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: Text(
              list.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PlaylistsGrid._title.copyWith(
                color: active
                    ? c.tintInk(list.covers.firstOrNull?.hue ?? 232)
                    : c.fg,
              ),
            ),
          ),
          const SizedBox(height: 1),
          ExcludeSemantics(
            child: Text(
              count == 0
                  ? context.l10n.emptyPlaylist
                  : context.l10n.trackCount(count),
              maxLines: 1,
              style: PlaylistsGrid._count.copyWith(color: c.fg3),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateTile extends StatelessWidget {
  const _CreateTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .97,
      semanticLabel: context.l10n.newPlaylist,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.fg.withValues(alpha: c.isDark ? .07 : .045),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Center(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: c.fg.withValues(alpha: c.isDark ? .12 : .08),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.add_rounded, size: 26, color: c.fg2),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: Text(
              context.l10n.newPlaylist,
              maxLines: 1,
              style: PlaylistsGrid._title.copyWith(color: c.fg2),
            ),
          ),
        ],
      ),
    );
  }
}
