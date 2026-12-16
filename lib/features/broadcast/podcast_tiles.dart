import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/eq_bars.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/swap.dart';
import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import 'broadcast_cover.dart';

/// 节目封面：按显示尺寸解码网络图，没有或加载失败时画一块浅底和播客图标。
class PodcastCover extends StatelessWidget {
  const PodcastCover({
    super.key,
    required this.url,
    required this.size,
    this.radius = 12,
  });

  final String? url;
  final double size, radius;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final placeholder = ColoredBox(
      color: c.isDark ? c.surfaceHigh : c.surface,
      child: Center(
        child: Icon(
          Icons.podcasts_rounded,
          size: (size * .34).clamp(18.0, 64.0),
          color: c.fg3,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: size,
        child: switch (url) {
          final url? => Image.network(
            url,
            width: size,
            height: size,
            cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, sync) => sync
                ? child
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      placeholder,
                      AnimatedOpacity(
                        opacity: frame == null ? 0 : 1,
                        duration: const Duration(milliseconds: 220),
                        child: child,
                      ),
                    ],
                  ),
            errorBuilder: (_, _, _) => placeholder,
          ),
          null => placeholder,
        },
      ),
    );
  }
}

/// 订阅网格里的一格：方形封面，下面是节目名和作者。
class PodcastFeedTile extends StatelessWidget {
  const PodcastFeedTile({
    super.key,
    required this.feed,
    required this.width,
    required this.onTap,
  });

  final PodcastFeed feed;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      semanticLabel: feed.title,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PodcastCover(url: feed.artwork, size: width, radius: 14),
            const SizedBox(height: 8),
            Text(
              feed.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
            if (feed.author.isNotEmpty)
              Text(
                feed.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, height: 1.35, color: c.fg3),
              ),
          ],
        ),
      ),
    );
  }
}

/// 目录节目的封面卡：横排推荐用。已订阅时封面右下角一个小勾。
class PodcastShowCard extends StatelessWidget {
  const PodcastShowCard({
    super.key,
    required this.show,
    required this.subscribed,
    required this.onTap,
    this.width = 132,
  });

  final PodcastDirectoryShow show;
  final bool subscribed;
  final VoidCallback onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      semanticLabel: show.title,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                PodcastCover(url: show.artwork, size: width, radius: 14),
                if (subscribed)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        color: Color(0x8C000000),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              show.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
            if (show.author.isNotEmpty)
              Text(
                show.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, height: 1.35, color: c.fg3),
              ),
          ],
        ),
      ),
    );
  }
}

/// 目录节目的一行：封面、名字、作者；行尾订阅按钮，已订阅显示勾。整行点按进入节目。
class PodcastShowRow extends StatelessWidget {
  const PodcastShowRow({
    super.key,
    required this.show,
    required this.subscribed,
    required this.busy,
    required this.onTap,
    required this.onSubscribe,
    this.showGenre = true,
  });

  static const _art = 52.0;

  /// 标题起始的横向位置，分隔线从这里画起。
  static const textStart = 14 + _art + 13;

  final PodcastDirectoryShow show;
  final bool subscribed, busy;
  final VoidCallback onTap, onSubscribe;

  /// 分类页里每行都是同一分类，不再重复显示。
  final bool showGenre;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return PressHighlight(
      onTap: onTap,
      semanticLabel: show.title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            PodcastCover(url: show.artwork, size: _art, radius: 12),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    show.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      color: c.fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (show.author.isNotEmpty) show.author,
                      if (showGenre && show.genre.isNotEmpty) show.genre,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: c.fg3),
                  ),
                ],
              ),
            ),
            SizedBox.square(
              dimension: 44,
              child: busy
                  ? Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.fg3,
                        ),
                      ),
                    )
                  : Pressable(
                      scale: .82,
                      onTap: subscribed ? null : onSubscribe,
                      semanticLabel: subscribed
                          ? l10n.subscribed
                          : l10n.subscribe,
                      child: Icon(
                        subscribed ? Icons.check_rounded : Icons.add_rounded,
                        size: 22,
                        color: subscribed ? c.fg3 : c.fg,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 今年的日期省去年份。
String _date(BuildContext context, DateTime date) {
  final locale = context.l10n.intlLocale;
  return date.year == DateTime.now().year
      ? DateFormat.MMMd(locale).format(date)
      : DateFormat.yMMMd(locale).format(date);
}

/// 单集时长按分钟读，不足一分钟按一分钟。
String _minutes(BuildContext context, Duration d) =>
    context.l10n.formatMinutes(((d.inSeconds + 59) ~/ 60).clamp(1, 1 << 30));

/// 单集一行：日期与时长、标题、收听进度；右侧播放和更多。整行点按打开单集详情，
/// 播放钮播放或暂停。
class EpisodeRow extends StatelessWidget {
  const EpisodeRow({
    super.key,
    required this.episode,
    required this.active,
    required this.playing,
    required this.pending,
    required this.failed,
    required this.position,
    required this.duration,
    required this.onTap,
    required this.onPlay,
    required this.onMore,
  });

  final PodcastEpisode episode;
  final bool active, playing, pending, failed;
  final Duration position, duration;

  /// 整行点按：打开单集详情。
  final VoidCallback onTap;

  /// 播放钮：播放或暂停这一集。
  final VoidCallback onPlay;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final finished = episode.played;
    final started =
        !finished && position > Duration.zero && duration > Duration.zero;
    final meta = [
      if (episode.published case final date?) _date(context, date),
      if (duration > Duration.zero) _minutes(context, duration),
      if (finished) l10n.finishedListening,
    ].join(' · ');
    final playLabel = l10n.playerActionFor(
      playing || pending ? l10n.pause : l10n.play,
      episode.title,
    );
    return PressHighlight(
      onTap: onTap,
      onLongPress: onMore,
      semanticLabel: episode.title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 4, 13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (active) ...[
                        EqBars(
                          playing: playing,
                          color: c.fg,
                          size: const Size(10, 11),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.fg3,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    episode.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.32,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: finished && !active ? c.fg3 : c.fg,
                    ),
                  ),
                  // 播放失败提示与收听进度之间淡入替换，出现、消失时高度过渡。
                  Swap(
                    resize: true,
                    alignment: AlignmentDirectional.topStart,
                    child: failed
                        ? Padding(
                            key: const ValueKey('failed'),
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(
                              l10n.playbackFailedRetry,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          )
                        : started
                        ? Padding(
                            key: const ValueKey('progress'),
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 64,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(2),
                                    child: LinearProgressIndicator(
                                      value:
                                          position.inMilliseconds /
                                          duration.inMilliseconds,
                                      minHeight: 3,
                                      color: c.fg,
                                      backgroundColor: c.fg.withValues(
                                        alpha: .1,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  l10n.timeRemaining(
                                    _minutes(context, duration - position),
                                  ),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: c.fg3,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Pressable(
              scale: .82,
              onTap: onPlay,
              semanticLabel: playLabel,
              child: SizedBox.square(
                dimension: 42,
                child: Center(
                  child: Swap(
                    pop: true,
                    child: pending
                        ? SizedBox.square(
                            key: const ValueKey('pending'),
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.fg2,
                            ),
                          )
                        : Icon(
                            playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            key: ValueKey(playing),
                            size: 27,
                            color: active ? c.fg : c.fg2,
                          ),
                  ),
                ),
              ),
            ),
            Pressable(
              scale: .82,
              onTap: onMore,
              semanticLabel: l10n.optionsForItem(episode.title),
              child: SizedBox(
                width: 36,
                height: 42,
                child: Icon(Icons.more_horiz_rounded, size: 21, color: c.fg3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 播放器显示用的单集曲目：标题是单集名，副标题是节目作者，封面优先用单集封面。
Track episodeTrack(PodcastEpisode episode, PodcastFeed feed) {
  // 单集自带封面时用单集的，和通知、锁屏一致；没有再用节目封面。
  final art = episode.artwork ?? feed.artwork;
  return Track(
    id: episode.id,
    title: episode.title,
    artist: feed.author.isEmpty ? feed.title : feed.author,
    album: feed.title,
    duration: episode.duration,
    quality: const AudioQuality.lossy('', ''),
    cover: art == null
        ? CoverArt(feed.id.hashCode)
        : broadcastCover(art, () => readNetworkImage(art)),
    indexKey: '#',
  );
}
