import 'dart:async';

import '../../design/empty_state.dart';
import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';
import '../../design/page_activity.dart';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/morph_tabs.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import 'history_format.dart';
import 'monthly_recap.dart';
import 'history_habits.dart';
import 'history_ranking.dart';
import 'history_recent.dart';
import 'history_timeline.dart';
import 'history_summary.dart';
import '../../design/page_surface.dart';
import '../../design/echo_dialog.dart';

/// 听歌记录：概览（总览、柱状图、听歌习惯）、排行榜、最近播放三个标签页。
/// 时段是概览与排行榜共用的二级选项。
///
/// 数据都来自 [ListeningHistorySource]；页面只持有当前选择和最近一次结果。
/// 切换时段或榜单时丢弃过期的请求结果；有新的播放写入时静默刷新。
class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.source,
    this.clock = DateTime.now,
    this.topLevel = false,
  });
  final ListeningHistorySource source;

  /// 从平板侧栏打开时是一级页面：不放返回键，标题放大，回首页走侧栏。
  final bool topLevel;

  /// 「今天」「昨天」等日期分组的参照时间；测试传入固定时间。
  final DateTime Function() clock;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> with PageActivity {
  ListeningRange _range = ListeningRange.week;
  ListeningRankKind _kind = ListeningRankKind.tracks;
  ListeningRankOrder _order = ListeningRankOrder.plays;
  bool _expanded = false;
  int _tab = 0;
  late final _pages = PageController(initialPage: _tab);
  late final _memory = PageMemory.maybeOf(context);
  final _positions = <String, RememberedScroll>{};

  void _remember() {
    _memory?.write('history/tab', _tab);
    _memory?.write('history/range', _range.name);
    _memory?.write('history/kind', _kind.name);
    _memory?.write('history/order', _order.name);
    _memory?.write('history/expanded', _expanded);
  }

  ListeningReport? _report;
  ListeningRanking? _ranking;
  bool _failed = false;
  bool _rankFailed = false;
  bool _reportDirty = true, _rankDirty = true;
  bool _readingReport = false, _readingRank = false;
  int? _destination;
  int _reportRequest = 0, _rankingRequest = 0;
  StreamSubscription<void>? _changes;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _tab = _memory?.index('history/tab', 3) ?? _tab;
    _range = _memory?.choice('history/range', ListeningRange.values) ?? _range;
    _kind = _memory?.choice('history/kind', ListeningRankKind.values) ?? _kind;
    _order =
        _memory?.choice('history/order', ListeningRankOrder.values) ?? _order;
    _expanded = _memory?.read<bool>('history/expanded') ?? false;
    _changes = widget.source.changes.listen((_) {
      _reportDirty = _rankDirty = true;
      _debounce?.cancel();
      if (pageActive) {
        _debounce = Timer(const Duration(milliseconds: 600), _refreshVisible);
      }
    });
  }

  @override
  void onPageActivityChanged(bool active) {
    _debounce?.cancel();
    if (active) {
      _refreshVisible();
      return;
    }
    if (_readingReport) {
      _reportRequest++;
      _readingReport = false;
      _reportDirty = true;
    }
    if (_readingRank) {
      _rankingRequest++;
      _readingRank = false;
      _rankDirty = true;
    }
  }

  void _refreshVisible() {
    if (!mounted || !pageActive) return;
    if (_debounce?.isActive == true &&
        (_tab == 1 ? _ranking != null : _report != null)) {
      return;
    }
    // 概览与最近播放共用一份报告，排行榜有独立的查询与空状态。
    if (_tab == 1) {
      if (_rankDirty && !_readingRank) unawaited(_loadRanking(keep: true));
    } else if (_reportDirty && !_readingReport) {
      unawaited(_loadReport());
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    for (final position in _positions.values) {
      position.dispose();
    }
    _debounce?.cancel();
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _loadReport() async {
    final id = ++_reportRequest;
    _reportDirty = false;
    _readingReport = true;
    try {
      final r = await widget.source.report(_range);
      if (!mounted || id != _reportRequest) return;
      setState(() {
        _report = r;
        _failed = false;
      });
    } on Object catch (e) {
      debugPrint('听歌记录读取失败：$e');
      if (mounted && id == _reportRequest) setState(() => _failed = true);
    } finally {
      if (mounted && id == _reportRequest) {
        _readingReport = false;
        _refreshVisible();
      }
    }
  }

  /// [keep] 为真时保留旧榜单直到新结果到来（后台刷新不闪空）。
  Future<void> _loadRanking({bool keep = false}) async {
    final id = ++_rankingRequest;
    _readingRank = true;
    _rankDirty = false;
    _rankFailed = false;
    if (!keep && _ranking != null) setState(() => _ranking = null);
    try {
      final r = await widget.source.ranking(
        _range,
        _kind,
        order: _order,
        limit: _expanded ? 100 : 10,
      );
      if (!mounted || id != _rankingRequest) return;
      setState(() => _ranking = r);
    } on Object catch (e) {
      debugPrint('排行榜读取失败：$e');
      if (mounted && id == _rankingRequest) setState(() => _rankFailed = true);
    } finally {
      if (mounted && id == _rankingRequest) {
        _readingRank = false;
        _refreshVisible();
      }
    }
  }

  void _setRange(ListeningRange r) {
    if (r == _range) return;
    setState(() {
      _range = r;
      _expanded = false;
      _reportRequest++;
      _rankingRequest++;
      _readingReport = _readingRank = false;
      _reportDirty = _rankDirty = true;
      _report = null;
      _ranking = null;
      _failed = _rankFailed = false;
    });
    _remember();
    _debounce?.cancel();
    _refreshVisible();
  }

  void _goTab(int i) {
    if (i == _tab) return;
    setState(() => _tab = i);
    _refreshVisible();
    _remember();
    final d = Motion.of(context, const Duration(milliseconds: 420));
    if (d == Duration.zero) {
      _pages.jumpToPage(i);
    } else {
      _destination = i;
      _pages
          .animateToPage(i, duration: d, curve: Motion.emphasized)
          .whenComplete(() {
            if (!mounted || _destination != i) return;
            _destination = null;
            if (_pages.hasClients) _didChangeTab(_pages.page?.round() ?? i);
          });
    }
  }

  void _didChangeTab(int i) {
    if (_destination != null || _tab == i) return;
    setState(() => _tab = i);
    _remember();
    _refreshVisible();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final pad = MediaQuery.paddingOf(context);
    return PageSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: pad.top),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                if (widget.topLevel)
                  const SizedBox(width: 24)
                else
                  Pressable(
                    scale: .86,
                    onTap: () => Navigator.of(context).maybePop(),
                    semanticLabel: l10n.back,
                    child: SizedBox(
                      width: 52,
                      height: 48,
                      child: Icon(
                        Icons.chevron_left_rounded,
                        size: 28,
                        color: c.fg,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    l10n.listeningHistory,
                    style: TextStyle(
                      fontSize: widget.topLevel ? 21 : 17,
                      fontWeight: widget.topLevel
                          ? FontWeight.w700
                          : FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                ),
                if (widget.source case final DeviceListeningHistory source)
                  IconButton(
                    tooltip: l10n.monthlyRecap,
                    icon: const Icon(Icons.calendar_month_outlined),
                    onPressed: () => showEchoDialog<void>(
                      context: context,
                      builder: (_) => MonthlyRecapDialog(source: source),
                    ),
                  ),
              ],
            ),
          ),
          // 一级：概览 / 排行榜 / 最近播放，点标签或左右滑动切换。
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: MorphTabs(
                labels: [
                  l10n.historyOverview,
                  l10n.historyRanking,
                  l10n.historyRecent,
                ],
                index: _tab,
                onChanged: _goTab,
              ),
            ),
          ),
          Expanded(
            child: PageView(
              controller: _pages,
              onPageChanged: _didChangeTab,
              children: [
                _KeepAlive(child: _overview(context, pad)),
                _KeepAlive(child: _rankingPage(context, pad)),
                _KeepAlive(child: _recentPage(context, pad)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _scroller(String id, EdgeInsets pad, List<Widget> children) {
    final position = _positions.putIfAbsent(id, RememberedScroll.new);
    position.restore(
      context,
      'history/$id',
      ready: id == 'ranking' ? _ranking != null : _report != null,
    );
    return CustomScrollView(
      controller: position.controller,
      key: PageStorageKey('history-$id'),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        ...children,
        SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 24)),
      ],
    );
  }

  /// 二级：时段小胶囊，概览和排行榜共用同一个选择。
  Widget _periods() => _PeriodChips(range: _range, onChanged: _setRange);

  /// 报告还没到、失败或为空时的占位；有数据时返回 null。
  Widget? _state(BuildContext context) {
    final l10n = context.l10n;
    final report = _report;
    if (_failed && report == null) {
      return _Message(
        title: l10n.historyLoadFailed,
        action: l10n.retry,
        onAction: _loadReport,
      );
    }
    if (report == null) return const SizedBox(height: 480);
    if (report.isEmpty) {
      return _Message(
        title: l10n.historyEmpty,
        detail: l10n.historyEmptyDetail,
      );
    }
    return null;
  }

  Widget _overview(BuildContext context, EdgeInsets pad) {
    final report = _report;
    final empty = _state(context);
    return _scroller('overview', pad, [
      SliverList.list(
        children: [
          _periods(),
          if (empty != null)
            empty
          else ...[
            StaggerIn(order: 0, child: HistorySummary(report: report!)),
            StaggerIn(order: 1, child: HistoryHabits(report: report)),
          ],
        ],
      ),
    ]);
  }

  Widget _rankingPage(BuildContext context, EdgeInsets pad) {
    final l10n = context.l10n;
    return _scroller('ranking', pad, [
      SliverToBoxAdapter(child: _periods()),
      if (_rankFailed && _ranking == null)
        SliverToBoxAdapter(
          child: _Message(
            title: l10n.historyLoadFailed,
            action: l10n.retry,
            onAction: _loadRanking,
          ),
        )
      else ...[
        HistoryRanking(
          range: _range,
          ranking: _ranking,
          kind: _kind,
          order: _order,
          expanded: _expanded,
          onKind: (k) {
            if (k == _kind) return;
            setState(() {
              _kind = k;
              _expanded = false;
            });
            _remember();
            _loadRanking();
          },
          onOrder: () {
            setState(
              () => _order = _order == ListeningRankOrder.plays
                  ? ListeningRankOrder.time
                  : ListeningRankOrder.plays,
            );
            _remember();
            _loadRanking();
          },
          onExpand: () {
            setState(() => _expanded = !_expanded);
            _remember();
            _loadRanking(keep: true);
          },
        ),
        if (_ranking?.entries.isEmpty == true)
          SliverToBoxAdapter(
            child: _Message(
              title: l10n.historyEmpty,
              detail: l10n.historyEmptyDetail,
            ),
          ),
      ],
    ]);
  }

  Widget _recentPage(BuildContext context, EdgeInsets pad) {
    final report = _report;
    final l10n = context.l10n;
    if (widget.source case final DeviceListeningHistory source) {
      return _scroller('recent', pad, [
        HistoryTimeline(
          source: source,
          now: widget.clock(),
          recent: report?.recent,
        ),
      ]);
    }
    return _scroller('recent', pad, [
      if (report == null)
        SliverToBoxAdapter(child: _state(context)!)
      else if (report.recent.isEmpty)
        SliverToBoxAdapter(
          child: _Message(
            title: l10n.historyEmpty,
            detail: l10n.historyEmptyDetail,
          ),
        )
      else
        HistoryRecent(events: report.recent, now: widget.clock()),
    ]);
  }
}

/// 翻页后保留各页的滚动位置和已入场的动画。
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _PeriodChips extends StatelessWidget {
  const _PeriodChips({required this.range, required this.onChanged});
  final ListeningRange range;
  final ValueChanged<ListeningRange> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final d = Motion.of(context, Motion.medium);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Row(
        children: [
          for (final r in ListeningRange.values) ...[
            if (r.index > 0) const SizedBox(width: 8),
            Pressable(
              scale: .94,
              onTap: () => onChanged(r),
              semanticLabel: historyRangeLabel(l10n, r),
              child: Semantics(
                selected: r == range,
                child: AnimatedContainer(
                  duration: d,
                  curve: Motion.emphasized,
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: r == range ? c.fg : c.surface,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: d,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: r == range
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: r == range ? c.bg : c.fg2,
                    ),
                    child: Text(historyRangeLabel(l10n, r)),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.title,
    this.detail,
    this.action,
    this.onAction,
  });
  final String title;
  final String? detail, action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 72),
    child: EchoEmptyState(
      icon: Icons.history_rounded,
      title: title,
      detail: detail,
      action: action,
      onAction: onAction,
    ),
  );
}
