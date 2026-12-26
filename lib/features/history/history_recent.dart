import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import 'history_format.dart';

/// 最近播放标签页：按天分组的时间线。网络曲库的歌带来源标签，没听完的标出听了多久。
class HistoryRecent extends StatelessWidget {
  const HistoryRecent({
    super.key,
    required this.events,
    required this.now,
    this.onPlay,
    this.actions,
  });
  final ValueChanged<ListeningEvent>? onPlay;
  final Widget Function(ListeningEvent event)? actions;
  final List<ListeningEvent> events;
  final DateTime now;

  static const _network = {'navidrome', 'smb', 'webdav', 'openlist', 'alist'};

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final groups = <DateTime, List<ListeningEvent>>{};
    for (final e in events) {
      final d = DateTime(e.playedAt.year, e.playedAt.month, e.playedAt.day);
      (groups[d] ??= []).add(e);
    }
    final card = c.isDark ? c.surface : const Color(0xFFFFFFFF);
    // 一个日期标题与每条记录各占一个惰性列表项，首末行合成同一张圆角卡。
    final rows = [
      for (final group in groups.entries)
        for (var i = -1; i < group.value.length; i++) (group, i),
    ];
    return SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final (group, i) = rows[index];
        final day = group.key;
        final list = group.value;
        if (i < 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    historyDayLabel(context, day, now),
                    style: TextStyle(fontSize: 13, color: c.fg3),
                  ),
                ),
                Text(
                  l10n.historyDayCount(list.length),
                  style: TextStyle(fontSize: 13, color: c.fg3),
                ),
              ],
            ),
          );
        }
        final e = list[i];
        const radius = Radius.circular(20);
        return GestureDetector(
          key: ValueKey(e.id),
          behavior: HitTestBehavior.opaque,
          onTap: onPlay == null ? null : () => onPlay!(e),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.vertical(
                top: i == 0 ? radius : Radius.zero,
                bottom: i == list.length - 1 ? radius : Radius.zero,
              ),
            ),
            child: Column(
              children: [
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 70, right: 14),
                    child: Container(height: 1, color: c.line),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        child: Text(
                          historyClock(context, e.playedAt),
                          style: TextStyle(
                            fontSize: 12,
                            color: c.fg3,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: CoverImage(
                          CoverArt(
                            e.trackId.hashCode & 0x7fffffff,
                            localTrackId: e.trackId.startsWith('sample-')
                                ? null
                                : e.trackId,
                          ),
                          radius: 9,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: c.fg,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    e.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.fg3,
                                    ),
                                  ),
                                ),
                                if (_network.contains(e.source)) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border.all(color: c.hair),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      l10n.historyNetworkSource,
                                      style: TextStyle(
                                        fontSize: 10,
                                        height: 15 / 10,
                                        color: c.fg2,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (e.partial)
                        Text(
                          l10n.historyPartial(_clock(e.listenedMs)),
                          style: TextStyle(fontSize: 11, color: c.fg3),
                        ),
                      if (actions != null) actions!(e),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _clock(int ms) {
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}
