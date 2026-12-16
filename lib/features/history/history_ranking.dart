import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/segmented_switch.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'history_format.dart';

/// 排行榜：歌曲·艺人·专辑分段切换与「按次数 / 按时长」、第一名卡片与 2–10 名列表。
class HistoryRanking extends StatelessWidget {
  const HistoryRanking({
    super.key,
    required this.range,
    required this.ranking,
    required this.kind,
    required this.order,
    required this.expanded,
    required this.onKind,
    required this.onOrder,
    required this.onExpand,
  });

  final ListeningRange range;
  final ListeningRanking? ranking;
  final ListeningRankKind kind;
  final ListeningRankOrder order;
  final bool expanded;
  final ValueChanged<ListeningRankKind> onKind;
  final VoidCallback onOrder, onExpand;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final entries = ranking?.entries ?? const <ListeningRankEntry>[];
    final kinds = SegmentedSwitch(
      segments: [
        (l10n.historyRankTracks, null),
        (l10n.historyRankArtists, null),
        (l10n.historyRankAlbums, null),
      ],
      index: kind.index,
      onChanged: (i) => onKind(ListeningRankKind.values[i]),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 种类用分段切换，排序放在右侧；时段在上一级的小选项里。
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 0),
          // 宽屏（平板横屏）不拉满整行，三段按合适宽度靠左，排序留在最右。
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                if (box.maxWidth >= 700) ...[
                  SizedBox(width: 420, child: kinds),
                  const Spacer(),
                ] else
                  Expanded(child: kinds),
                const SizedBox(width: 6),
                Pressable(
                  scale: .92,
                  onTap: onOrder,
                  semanticLabel: order == ListeningRankOrder.plays
                      ? l10n.historyByPlays
                      : l10n.historyByTime,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Row(
                      children: [
                        AnimatedSwitcher(
                          duration: Motion.of(context, Motion.fast),
                          child: Text(
                            order == ListeningRankOrder.plays
                                ? l10n.historyByPlays
                                : l10n.historyByTime,
                            key: ValueKey(order),
                            style: TextStyle(fontSize: 13, color: c.fg2),
                          ),
                        ),
                        const SizedBox(width: 3),
                        AnimatedRotation(
                          turns: order == ListeningRankOrder.plays ? 0 : .5,
                          duration: Motion.of(context, Motion.medium),
                          curve: Motion.springOf(context),
                          child: Icon(
                            Icons.swap_vert_rounded,
                            size: 16,
                            color: c.fg2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 360)),
            switchInCurve: Motion.emphasized,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [
                for (final p in previous) Positioned.fill(child: p),
                ?current,
              ],
            ),
            transitionBuilder: (child, a) =>
                FadeTransition(opacity: a, child: child),
            child: KeyedSubtree(
              key: ValueKey(
                '${range.name}${kind.name}${order.name}${ranking == null}',
              ),
              child: ranking == null
                  ? const SizedBox(height: 360)
                  : entries.isEmpty
                  ? const SizedBox(height: 24)
                  : _Board(
                      range: range,
                      entries: entries,
                      kind: kind,
                      order: order,
                      compared: ranking!.compared,
                    ),
            ),
          ),
        ),
        if (entries.length >= 10 || expanded)
          Center(
            child: Pressable(
              scale: .95,
              onTap: onExpand,
              semanticLabel: expanded
                  ? l10n.historyShowLess
                  : l10n.historyShowTop100,
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 14, 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        expanded
                            ? l10n.historyShowLess
                            : l10n.historyShowTop100,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: c.fg2,
                        ),
                      ),
                      const SizedBox(width: 2),
                      AnimatedRotation(
                        turns: expanded ? -.25 : .25,
                        duration: Motion.of(context, Motion.medium),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: c.fg3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Board extends StatelessWidget {
  const _Board({
    required this.range,
    required this.entries,
    required this.kind,
    required this.order,
    required this.compared,
  });

  final ListeningRange range;
  final List<ListeningRankEntry> entries;
  final ListeningRankKind kind;
  final ListeningRankOrder order;
  final bool compared;

  @override
  Widget build(BuildContext context) {
    double measure(ListeningRankEntry e) => order == ListeningRankOrder.plays
        ? e.plays.toDouble()
        : e.listenedMs.toDouble();
    final top = measure(entries.first);
    double share(ListeningRankEntry e) =>
        top <= 0 ? 0 : (measure(e) / top).clamp(0, 1);
    return Column(
      children: [
        _Enter(
          order: 0,
          child: _TopCard(
            entry: entries.first,
            range: range,
            kind: kind,
            order: order,
            compared: compared,
          ),
        ),
        const SizedBox(height: 4),
        for (final (i, e) in entries.indexed.skip(1))
          _Enter(
            // 只给第一屏错开入场，后面的直接出现。
            order: i < 12 ? i : 0,
            child: _Row(
              rank: i + 1,
              entry: e,
              kind: kind,
              order: order,
              compared: compared,
              share: share(e),
            ),
          ),
      ],
    );
  }
}

String _value(
  AppLocalizations l10n,
  ListeningRankEntry e,
  ListeningRankOrder o,
) => o == ListeningRankOrder.plays
    ? historyPlays(l10n, e.plays)
    : historyDuration(l10n, e.listenedMs);

String _other(
  AppLocalizations l10n,
  ListeningRankEntry e,
  ListeningRankOrder o,
) => o == ListeningRankOrder.plays
    ? historyDuration(l10n, e.listenedMs)
    : historyPlays(l10n, e.plays);

String _subtitle(
  AppLocalizations l10n,
  ListeningRankEntry e,
  ListeningRankKind k,
) => k == ListeningRankKind.artists
    ? l10n.historyTrackCount(e.tracks)
    : e.subtitle;

CoverArt _cover(ListeningRankEntry e) =>
    CoverArt(e.key.hashCode & 0x7fffffff, localTrackId: e.coverTrackId);

/// 第一名：白底卡片、大封面和纯色的大字「1」，不用渐变。
class _TopCard extends StatelessWidget {
  const _TopCard({
    required this.entry,
    required this.range,
    required this.kind,
    required this.order,
    required this.compared,
  });

  final ListeningRankEntry entry;
  final ListeningRange range;
  final ListeningRankKind kind;
  final ListeningRankOrder order;
  final bool compared;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final round = kind == ListeningRankKind.artists;
    final sub = _subtitle(l10n, entry, kind);
    return Semantics(
      container: true,
      label:
          '${l10n.historyNumberOne(historyRangeLabel(l10n, range))} '
          '${entry.title} ${_value(l10n, entry, order)}',
      child: ExcludeSemantics(
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.isDark ? c.surface : const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                right: -2,
                top: -14,
                child: Text(
                  '1',
                  style: TextStyle(
                    fontSize: 96,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -4,
                    color: c.fg.withValues(alpha: c.isDark ? .08 : .055),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: round ? BoxShape.circle : BoxShape.rectangle,
                      borderRadius: round ? null : BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: Color(c.isDark ? 0x40000000 : 0x1F000000),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: SizedBox.square(
                      dimension: 104,
                      child: CoverImage(_cover(entry), radius: round ? 52 : 10),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 104,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  l10n.historyNumberOne(
                                    historyRangeLabel(l10n, range),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: .2,
                                    color: c.fg3,
                                  ),
                                ),
                              ),
                              // 蝉联第一不标「—」，只标新上榜或名次上升。
                              if (compared && entry.previousRank != 1) ...[
                                const SizedBox(width: 8),
                                _Move(rank: 1, previous: entry.previousRank),
                              ],
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 20,
                              height: 26 / 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.4,
                              color: c.fg,
                            ),
                          ),
                          if (sub.isNotEmpty)
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: c.fg2),
                            ),
                          const Spacer(),
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: _value(l10n, entry, order),
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.2,
                                    color: c.fg,
                                  ),
                                ),
                                TextSpan(
                                  text: '   ${_other(l10n, entry, order)}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: c.fg3,
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.rank,
    required this.entry,
    required this.kind,
    required this.order,
    required this.compared,
    required this.share,
  });

  final int rank;
  final ListeningRankEntry entry;
  final ListeningRankKind kind;
  final ListeningRankOrder order;
  final bool compared;

  /// 相对第一名的比例，画成标题下的细条。
  final double share;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final round = kind == ListeningRankKind.artists;
    final sub = _subtitle(l10n, entry, kind);
    final podium = rank <= 3;
    return Semantics(
      container: true,
      label: '$rank ${entry.title} ${_value(l10n, entry, order)}',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 22, 9),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: podium ? 20 : 17,
                    height: 1,
                    fontWeight: podium ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: -.5,
                    color: podium ? c.fg : c.fg3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox.square(
                dimension: 54,
                child: CoverImage(_cover(entry), radius: round ? 27 : 8),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: c.fg,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _value(l10n, entry, order),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.fg,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: c.fg3),
                          ),
                        ),
                        if (compared) ...[
                          const SizedBox(width: 10),
                          _Move(rank: rank, previous: entry.previousRank),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    _Share(value: share, strong: podium),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 细长的纯色比例条：底轨很淡，填充用正文色降透明度，前三名稍深。
class _Share extends StatelessWidget {
  const _Share({required this.value, required this.strong});
  final double value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      height: 3,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.fg.withValues(alpha: c.isDark ? .08 : .06),
          borderRadius: BorderRadius.circular(2),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: value),
            duration: Motion.of(context, const Duration(milliseconds: 700)),
            curve: Motion.emphasized,
            builder: (_, v, _) => FractionallySizedBox(
              widthFactor: v.clamp(.02, 1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.fg.withValues(alpha: strong ? .55 : .26),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 名次变化：▲2、▼1、—，上一时段没上榜时为 NEW。
class _Move extends StatelessWidget {
  const _Move({required this.rank, required this.previous});
  final int rank;
  final int? previous;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    const style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final prev = previous;
    if (prev == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          border: Border.all(color: c.hair),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          context.l10n.historyNew,
          style: style.copyWith(fontSize: 10, letterSpacing: .8, color: c.fg),
        ),
      );
    }
    final d = prev - rank;
    if (d == 0) return Text('—', style: style.copyWith(color: c.fg3));
    final up = d > 0;
    final color = up
        ? (c.isDark ? const Color(0xFF4CD38A) : const Color(0xFF1F9D55))
        : (c.isDark ? const Color(0xFFFF7A6E) : const Color(0xFFD2483C));
    return Text(
      '${up ? '▲' : '▼'}${d.abs()}',
      style: style.copyWith(color: color),
    );
  }
}

/// 列表项依次上浮淡入。
class _Enter extends StatefulWidget {
  const _Enter({required this.order, required this.child});
  final int order;
  final Widget child;

  @override
  State<_Enter> createState() => _EnterState();
}

class _EnterState extends State<_Enter> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );
  late final _t = CurvedAnimation(parent: _c, curve: Motion.emphasized);
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status != AnimationStatus.dismissed || _delay != null) return;
    if (Motion.reduced(context)) {
      _c.value = 1;
      return;
    }
    _delay = Timer(Duration(milliseconds: 36 * widget.order), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _t,
    child: AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 12 * (1 - _t.value)),
        child: child,
      ),
      child: widget.child,
    ),
  );
}
