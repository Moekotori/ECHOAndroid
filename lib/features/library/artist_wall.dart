import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/eq_bars.dart';
import '../../design/pressable.dart';
import '../artist_info/artist_info.dart';
import '../artist_info/artist_portrait.dart';
import 'library_browse.dart';
import 'track.dart';
import '../../l10n/localization.dart';

/// 艺人墙用到的单个艺人摘要：代表封面、曲目数和播放次数。
class ArtistSummary {
  /// [albums] 由曲库提供带键的专辑时传入（本机 Room 专辑），否则按曲目归组。
  ArtistSummary(this.group, {List<Album>? albums})
    : albums = albums ?? albumsOf(group.tracks),
      plays = group.tracks.fold(0, (sum, t) => sum + t.playCount);

  final BrowseGroup group;
  final List<Album> albums;
  final int plays;

  String displayName(AppLocalizations l10n) =>
      group.name.isEmpty ? l10n.unknownArtist : group.name;
  List<Track> get tracks => group.tracks;

  /// 每位艺人本次启动随机抽中的专辑，按艺人名记住，墙、聚光卡和艺人页显示同一张，
  /// 列表重建或头像飞入时不会换图。抽中的专辑不在了才重抽。
  static final _picks = <String, String>{};
  static final _random = math.Random();

  late final Album album = () {
    if (albums.isEmpty) return group.album;
    final picked = _picks[group.name];
    for (final a in albums) {
      if (a.title == picked) return a;
    }
    final a = albums[_random.nextInt(albums.length)];
    _picks[group.name] = a.title;
    return a;
  }();

  CoverArt get cover => album.lead.cover;
  double get hue => cover.hue;

  String summary(AppLocalizations l10n) => albums.length > 1
      ? l10n.albumsAndTracks(albums.length, tracks.length)
      : l10n.trackCount(tracks.length);
}

/// 艺人没有独立头像时，用随机抽中的一张专辑封面裁成圆形头像。
class ArtistAvatar extends StatelessWidget {
  const ArtistAvatar({
    super.key,
    required this.artist,
    this.ring = true,
    this.portrait,
  });
  final ArtistSummary artist;
  final bool ring;
  final ArtistPortraitSource? portrait;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: HSLColor.fromAHSL(
              c.isDark ? .55 : .35,
              artist.hue,
              .6,
              .35,
            ).toColor(),
            blurRadius: 22,
            spreadRadius: -8,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Container(
        padding: EdgeInsets.all(ring ? 2.5 : 0),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: ring
              ? Border.all(
                  color: c.tintInk(artist.hue).withValues(alpha: .35),
                  width: 1,
                )
              : null,
        ),
        child: ClipOval(
          child: RepaintBoundary(
            child: ArtistPortrait(
              source: portrait,
              fallback: CoverImage(artist.cover, radius: 0, border: false),
            ),
          ),
        ),
      ),
    );
  }
}

/// 墙顶的「最常听」大卡：模糊封面作底，大头像、播放次数和一键播放。
class ArtistSpotlight extends StatelessWidget {
  const ArtistSpotlight({
    super.key,
    required this.artist,
    required this.onOpen,
    required this.onPlay,
  });
  final ArtistSummary artist;
  final VoidCallback onOpen, onPlay;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = c.tintInk(artist.hue);
    return Pressable(
      scale: .98,
      onTap: onOpen,
      semanticLabel: context.l10n.topArtistSemantics(
        artist.displayName(context.l10n),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // 保留播放按钮的触控区，文字较大时缩小头像，把播放次数另起一行。
          final scaled = MediaQuery.textScalerOf(context).scale(12.5);
          final compact = box.maxWidth < 210 + 14 * scaled;
          final gap = compact ? 12.0 : 18.0;
          final avatar = (box.maxWidth - 34 - 46 - gap - 10 * scaled).clamp(
            64.0,
            112.0,
          );
          final summary = artist.summary(context.l10n);
          final plays = context.l10n.playCountValue(artist.plays);
          return Container(
            constraints: const BoxConstraints(minHeight: 156),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: c.surface,
            ),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Positioned.fill(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 36, sigmaY: 36),
                    child: Transform.scale(
                      scale: 1.6,
                      child: CoverImage(artist.cover, radius: 0, border: false),
                    ),
                  ),
                ),
                // 宽卡（平板横屏）上文字离左缘很近，提亮层要在头像后就铺满，否则文字压在饱和色上看不清。
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        stops: box.maxWidth > 640 ? const [.08, .3] : null,
                        colors: c.isDark
                            ? const [Color(0x33000000), Color(0x99000000)]
                            : const [Color(0x22FFFFFF), Color(0xB3FFFFFF)],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 16, 18),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: avatar,
                        child: ArtistAvatar(artist: artist, ring: false),
                      ),
                      SizedBox(width: gap),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.l10n.topArtist,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.2,
                                color: ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              artist.displayName(context.l10n),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 22,
                                height: 1.15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.4,
                                color: c.fg,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              compact
                                  ? '$summary\n$plays'
                                  : context.l10n.itemSummary(summary, plays),
                              maxLines: compact ? 3 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: c.fg2,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Pressable(
                        scale: .9,
                        onTap: onPlay,
                        semanticLabel: context.l10n.playNamedItem(
                          artist.displayName(context.l10n),
                        ),
                        child: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: c.fg,
                          ),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 28,
                            color: c.bg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 网格里的单个艺人：圆形封面头像、名字、专辑与曲目数。正在播放时头像上叠跳动条。
class ArtistTile extends StatelessWidget {
  const ArtistTile({
    super.key,
    required this.artist,
    required this.nowPlaying,
    required this.playing,
    required this.onTap,
    this.heroTag,
  });
  // 头像比网格宽度少 8，文字上方和两行之间合计 12。
  static double captionHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    final name = (scale.scale(13.5) * 18 / 13.5).ceilToDouble();
    final summary = (scale.scale(11.5) * 16 / 11.5).ceilToDouble();
    return 6 + name + summary;
  }

  final ArtistSummary artist;
  final bool nowPlaying, playing;
  final VoidCallback onTap;

  /// 打开艺人页时头像飞入的标记；同一页面内须唯一。
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .95,
      onTap: onTap,
      semanticLabel: context.l10n.artistDetailsSemantics(
        artist.displayName(context.l10n),
        artist.summary(context.l10n),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (heroTag == null)
                    ArtistAvatar(artist: artist)
                  else
                    Hero(
                      tag: heroTag!,
                      child: ArtistAvatar(artist: artist),
                    ),
                  if (nowPlaying)
                    Center(
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0x8C000000),
                        ),
                        alignment: Alignment.center,
                        child: EqBars(playing: playing),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            artist.displayName(context.l10n),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 18 / 13.5,
              fontWeight: FontWeight.w600,
              letterSpacing: -.1,
              color: nowPlaying ? c.tintInk(artist.hue) : c.fg,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            artist.summary(context.l10n),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 16 / 11.5,
              color: c.fg3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
