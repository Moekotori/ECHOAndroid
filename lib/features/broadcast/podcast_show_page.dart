import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/empty_state.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/page_surface.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'broadcast_widgets.dart';
import 'episode_detail_page.dart';
import 'podcast_tiles.dart';

/// 一个播客节目：大封面和标题，继续收听，搜索与分页的单集列表。
class PodcastShowPage extends StatefulWidget {
  const PodcastShowPage({super.key, required this.library, required this.feed});

  final BroadcastLibrary library;
  final PodcastFeed feed;

  @override
  State<PodcastShowPage> createState() => _PodcastShowPageState();
}

class _PodcastShowPageState extends State<PodcastShowPage> {
  static const _bar = 52.0;

  late PodcastFeed _feed = widget.feed;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _frost = FrostController();
  final _offset = ValueNotifier<double>(0);
  Timer? _delay;
  String _query = '';
  int _index = 0;
  bool _editing = false;

  /// 收听进度变化或标记已听时安静刷新：保留当前列表，不闪加载圈。
  bool _quiet = false;
  late Future<PodcastEpisodePage> _episodes = _readPage();
  late final StreamSubscription<void> _progress;

  Future<PodcastEpisodePage> _readPage() =>
      widget.library.episodes(_feed.id, query: _query, page: _index);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _offset.value = _scroll.offset;
      _frost.update(_scroll.offset);
    });
    _progress = widget.library.podcastProgress.listen(
      (_) => _load(quiet: true),
      onError: (Object _) {},
    );
  }

  @override
  void dispose() {
    unawaited(_progress.cancel());
    _delay?.cancel();
    _search.dispose();
    _scroll.dispose();
    _frost.dispose();
    _offset.dispose();
    super.dispose();
  }

  void _searchFor(String value, {bool immediate = false}) {
    final term = value.trim();
    if (term == _query && !(_delay?.isActive ?? false)) return;
    _delay?.cancel();
    _query = term;
    if (term.isEmpty || immediate) {
      _load(page: 0);
    } else {
      _delay = Timer(const Duration(milliseconds: 220), () => _load(page: 0));
      setState(() {});
    }
  }

  void _load({int? page, bool quiet = false}) {
    if (!mounted) return;
    setState(() {
      _quiet = quiet;
      _index = page ?? _index;
      _episodes = _readPage();
    });
  }

  Future<void> _refresh() => _edit(() async {
    final feed = await widget.library.refreshFeed(_feed.id);
    if (!mounted) return;
    _feed = feed;
    _load(page: 0, quiet: true);
  });

  Future<void> _options() async {
    final choice = await showActionSheet<String>(
      context,
      title: _feed.title,
      rows: [
        (
          'remove',
          Icons.remove_circle_outline_rounded,
          context.l10n.unsubscribe,
        ),
      ],
    );
    if (mounted && choice == 'remove') await _remove();
  }

  Future<void> _remove() async {
    final confirmed = await showEchoSheet<bool>(
      context,
      builder: (context) => SheetFrame(
        title: context.l10n.confirmUnsubscribe,
        note: context.l10n.unsubscribeDetail,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SheetButton(
                  label: context.l10n.back,
                  onTap: () => Navigator.of(context).pop(false),
                ),
                const SizedBox(width: 8),
                SheetButton(
                  label: context.l10n.unsubscribe,
                  primary: true,
                  onTap: () => Navigator.of(context).pop(true),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _edit(() async {
      await widget.library.unfollow(_feed.id);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _edit(Future<void> Function() operation) async {
    if (_editing) return;
    setState(() => _editing = true);
    try {
      await operation();
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.podcastRefreshFailed);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> _play(PodcastEpisode episode, {bool restart = false}) async {
    final player = PlayerScope.read(context);
    if (!restart &&
        player.track?.id == episode.id &&
        !player.ended &&
        (!episode.played || player.playing || player.buffering)) {
      player.toggle(selectPhone: true);
      return;
    }
    player.expectBroadcast(episodeTrack(episode, _feed));
    try {
      await player.startLocal(
        () => widget.library.playEpisode(episode.id, restart: restart),
      );
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.episodePlaybackFailed);
    }
  }

  /// 打开单集详情；回来后安静刷新，带回在详情里改过的已听状态和进度。
  Future<void> _openEpisode(PodcastEpisode episode) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => EpisodeDetailPage(
          library: widget.library,
          feed: _feed,
          episode: episode,
        ),
      ),
    );
    _load(quiet: true);
  }

  Future<void> _continue() async {
    try {
      final episode = await widget.library.continueEpisode(_feed.id);
      if (!mounted) return;
      final player = PlayerScope.read(context);
      if (episode != null &&
          !(player.track?.id == episode.id &&
              (player.playing || player.buffering))) {
        await _play(episode);
      }
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.listeningProgressFailed);
    }
  }

  Future<void> _episodeOptions(PodcastEpisode episode) async {
    final finished = episode.played;
    final choice = await showActionSheet<String>(
      context,
      title: episode.title,
      rows: [
        ('restart', Icons.replay_rounded, context.l10n.playFromBeginning),
        (
          'mark',
          finished ? Icons.remove_done_rounded : Icons.done_all_rounded,
          finished ? context.l10n.markUnfinished : context.l10n.markFinished,
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'restart') {
      await _play(episode, restart: true);
    } else {
      await _edit(() async {
        await widget.library.markPlayed(episode.id, !finished);
        _load(quiet: true);
      });
    }
  }

  Widget _episodeRow(PodcastEpisode episode, PlayerController player) {
    final active = player.track?.id == episode.id;
    return EpisodeRow(
      key: ValueKey(episode.id),
      episode: episode,
      active: active,
      playing: active && player.playing,
      pending: active && player.buffering,
      failed: active && player.hasError,
      position: active ? player.position : episode.position,
      duration: active && player.duration > Duration.zero
          ? player.duration
          : episode.duration,
      onTap: () => _openEpisode(episode),
      onPlay: () => _play(episode),
      onMore: _editing ? null : () => _episodeOptions(episode),
    );
  }

  Widget _episodeList(
    AsyncSnapshot<PodcastEpisodePage> snapshot,
    PlayerController player,
  ) {
    final settled =
        _delay?.isActive != true &&
        (snapshot.connectionState == ConnectionState.done || _quiet);
    final data = settled ? snapshot.data : null;
    if (settled &&
        snapshot.hasError &&
        snapshot.connectionState == ConnectionState.done) {
      return BroadcastFeedback(
        key: const ValueKey('error'),
        context.l10n.episodesReadError,
        onRetry: _load,
      );
    }
    if (data == null) {
      return Padding(
        key: const ValueKey('loading'),
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: EchoColors.of(context).fg3,
            ),
          ),
        ),
      );
    }
    if (data.episodes.isEmpty) {
      final l = context.l10n;
      return EchoEmptyState(
        key: const ValueKey('empty'),
        icon: _query.isEmpty ? Icons.podcasts_rounded : Icons.search_rounded,
        title: _query.isEmpty ? l.noPlayableEpisodes : l.noMatchingEpisodes,
        action: _index > 0
            ? l.previousPage
            : _query.isEmpty
            ? l.refreshEpisodes
            : l.clearSearch,
        onAction: () {
          if (_index > 0) {
            _load(page: _index - 1);
          } else if (_query.isNotEmpty) {
            _search.clear();
            _searchFor('');
          } else if (!_editing) {
            unawaited(_refresh());
          }
        },
      );
    }
    return Column(
      key: ValueKey(('page', _query, _index)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BroadcastGroup(
          children: [
            for (final (i, episode) in data.episodes.indexed)
              StaggerIn(
                order: math.min(i, 8),
                child: _episodeRow(episode, player),
              ),
          ],
        ),
        if (data.hasNext || _index > 0)
          _Pager(
            page: _index + 1,
            onPrevious: _index > 0 ? () => _load(page: _index - 1) : null,
            onNext: data.hasNext ? () => _load(page: _index + 1) : null,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final cover = math.min(width - 160, 220.0);
    final player = PlayerScope.of(context);
    // 自带透明 Material：从任意导航栈推入都有正确的文字样式和输入框。
    return PageSurface(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            FutureBuilder(
              future: _episodes,
              builder: (context, snapshot) => CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(
                    child: SizedBox(height: pad.top + _bar + 8),
                  ),
                  SliverToBoxAdapter(
                    child: StaggerIn(
                      order: 0,
                      child: _Cover(
                        url: _feed.artwork,
                        size: cover,
                        offset: _offset,
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: StaggerIn(order: 1, child: _Heading(feed: _feed)),
                  ),
                  SliverToBoxAdapter(
                    child: StaggerIn(
                      order: 2,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 22, 16, 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: _ActionButton(
                                icon: Icons.play_arrow_rounded,
                                label: context.l10n.continueListening,
                                primary: true,
                                onTap: _continue,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ActionButton(
                                icon: Icons.refresh_rounded,
                                label: context.l10n.refreshEpisodes,
                                busy: _editing,
                                onTap: _editing ? null : _refresh,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: StaggerIn(
                      order: 3,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: EchoSearchField(
                          controller: _search,
                          hint: context.l10n.searchEpisodes,
                          onChanged: _searchFor,
                          onSubmitted: (value) =>
                              _searchFor(value, immediate: true),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Swap(
                      resize: true,
                      alignment: Alignment.topCenter,
                      key: ValueKey(_query),
                      child: _episodeList(snapshot, player),
                    ),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 16)),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: FrostedBar(
                frost: _frost,
                child: Padding(
                  padding: EdgeInsets.only(top: pad.top),
                  child: SizedBox(
                    height: _bar,
                    child: Row(
                      children: [
                        const SizedBox(width: 4),
                        EchoIconButton(
                          icon: Icons.chevron_left_rounded,
                          iconSize: 32,
                          label: context.l10n.back,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                        Expanded(
                          child: ValueListenableBuilder<double>(
                            valueListenable: _offset,
                            builder: (context, y, child) => Opacity(
                              opacity: ((y - cover - 24) / 26).clamp(0.0, 1.0),
                              child: child,
                            ),
                            child: Text(
                              _feed.title,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.2,
                                color: c.fg,
                              ),
                            ),
                          ),
                        ),
                        EchoIconButton(
                          icon: Icons.more_horiz_rounded,
                          label: context.l10n.showOptions,
                          onTap: _editing ? null : _options,
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 大封面。上滑时略微缩小并淡出，下拉越界时轻微放大。
class _Cover extends StatelessWidget {
  const _Cover({required this.url, required this.size, required this.offset});

  final String? url;
  final double size;
  final ValueNotifier<double> offset;

  @override
  Widget build(BuildContext context) => Center(
    child: ValueListenableBuilder<double>(
      valueListenable: offset,
      builder: (context, y, child) {
        final scale = y < 0
            ? 1 + math.min(-y, 160) / 700
            : 1 - (y / size).clamp(0.0, 1.0) * .1;
        final fade = 1 - (y / (size * 1.1)).clamp(0.0, 1.0) * .7;
        return Opacity(
          opacity: fade,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
              color: Color(0x47000000),
              blurRadius: 40,
              spreadRadius: -14,
              offset: Offset(0, 22),
            ),
          ],
        ),
        child: PodcastCover(url: url, size: size, radius: 18),
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading({required this.feed});

  final PodcastFeed feed;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
      child: Column(
        children: [
          Text(
            feed.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
              height: 1.22,
              color: c.fg,
            ),
          ),
          if (feed.author.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              feed.author,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: c.fg2,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 节目页的两枚主操作，与专辑页的「播放 / 随机」同一种外观。
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary, busy;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = primary ? c.bg : c.fg;
    return Pressable(
      scale: .95,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: primary ? c.fg : c.fg.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              child: busy
                  ? SizedBox.square(
                      key: const ValueKey('busy'),
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ink,
                      ),
                    )
                  : Icon(icon, key: ValueKey(icon), size: 21, color: ink),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单集分页：上一页、页码、下一页，都是不带底色的文字。
class _Pager extends StatelessWidget {
  const _Pager({required this.page, this.onPrevious, this.onNext});

  final int page;
  final VoidCallback? onPrevious, onNext;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    Widget link(String label, IconData icon, VoidCallback? onTap, bool lead) =>
        Pressable(
          scale: .92,
          onTap: onTap,
          semanticLabel: label,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (lead)
                  Icon(icon, size: 20, color: onTap == null ? c.fg3 : c.fg),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: onTap == null ? c.fg3 : c.fg,
                  ),
                ),
                if (!lead)
                  Icon(icon, size: 20, color: onTap == null ? c.fg3 : c.fg),
              ],
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          link(
            context.l10n.previousPage,
            Icons.chevron_left_rounded,
            onPrevious,
            true,
          ),
          const SizedBox(width: 6),
          Text(
            '$page',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: c.fg2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 6),
          link(
            context.l10n.nextPage,
            Icons.chevron_right_rounded,
            onNext,
            false,
          ),
        ],
      ),
    );
  }
}
