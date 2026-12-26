import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';

import '../../design/colors.dart';
import '../../design/search_field.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'broadcast_widgets.dart';
import 'podcast_category_page.dart';
import 'podcast_directory.dart';
import 'podcast_errors.dart';
import 'podcast_tiles.dart';

/// 播客：搜索（我的订阅和播客目录）、我的订阅网格、热门推荐横排和按分类发现。
/// 添加 RSS 的入口在互联页标题栏，经 [PodcastPageState.add] 打开。
class PodcastPage extends StatefulWidget {
  const PodcastPage({
    super.key,
    required this.library,
    this.memoryKey = 'podcasts',
  });

  final String memoryKey;

  final BroadcastLibrary library;

  @override
  State<PodcastPage> createState() => PodcastPageState();
}

class PodcastPageState extends State<PodcastPage> with PodcastSubscribing {
  final _search = TextEditingController();
  final _position = RememberedScroll();
  late final _memory = PageMemory.maybeOf(context);
  late final _region = podcastRegion(context);
  String _query = '';
  Timer? _delay;
  int _searchGeneration = 0;
  List<PodcastDirectoryShow>? _results;
  bool _searching = false;
  bool _searchFailed = false;
  List<PodcastDirectoryShow>? _top;
  bool _topFailed = false;
  bool _adding = false;

  bool get _isLink => isBroadcastLink(_query);

  PodcastFeed? get _existingLink => _isLink
      ? feeds?.where((feed) => feed.url.trim() == _query).firstOrNull
      : null;

  @override
  BroadcastLibrary get podcastLibrary => widget.library;

  @override
  void initState() {
    super.initState();
    final last = _memory?.read<String>('${widget.memoryKey}/query') ?? '';
    if (isBroadcastLink(last)) {
      _memory?.write('${widget.memoryKey}/query', null);
    } else {
      _search.text = last;
    }
    loadFeeds();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadTop();
      if (_search.text.trim().isNotEmpty) _searchFor(_search.text);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _search.dispose();
    _position.dispose();
    super.dispose();
  }

  Future<void> _loadTop() async {
    setState(() {
      _top = null;
      _topFailed = false;
    });
    try {
      final shows = await widget.library.topPodcasts(country: _region);
      if (mounted) setState(() => _top = shows);
    } catch (_) {
      if (mounted) setState(() => _topFailed = true);
    }
  }

  void _changed(String value) {
    _delay?.cancel();
    _searchGeneration++;
    final query = value.trim();
    final link = isBroadcastLink(query);
    _memory?.write('${widget.memoryKey}/query', link ? null : query);
    setState(() {
      _query = query;
      _results = null;
      _searchFailed = false;
      _searching = !link && query.length >= 2;
    });
    if (!_searching) return;
    _delay = Timer(const Duration(milliseconds: 350), () => _searchFor(query));
  }

  Future<void> _searchFor(String value) async {
    _delay?.cancel();
    final query = value.trim();
    final generation = ++_searchGeneration;
    setState(() {
      _query = query;
      _searching = query.length >= 2 && !isBroadcastLink(query);
      _searchFailed = false;
      _results = null;
    });
    if (!_searching) return;
    try {
      final results = await widget.library.searchPodcasts(
        query,
        country: _region,
      );
      if (mounted && generation == _searchGeneration) {
        setState(() => _results = results);
      }
    } catch (_) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searchFailed = true);
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  /// 打开订阅弹层，成功后进入该节目。
  Future<void> add() async {
    if (_adding) return;
    _adding = true;
    final l = context.l10n;
    final link = _isLink ? _query : '';
    try {
      final existing = _existingLink;
      if (existing != null) {
        await openFeed(existing);
        return;
      }
      PodcastFeed? added;
      final confirmed = await showBroadcastInput(
        context,
        title: l.subscribeToPodcast,
        addressLabel: l.podcastAddressLabel,
        initialAddress: link,
        submitLabel: l.subscribe,
        errorMessage: l.podcastReadError,
        checkAddress: (address) => podcastAddressProblem(l, address),
        describeError: (error) => podcastSubscribeMessage(l, error),
        submit: (_, url) async => added = await widget.library.subscribe(url),
      );
      if (!mounted || confirmed != true || added == null) return;
      if (link.isNotEmpty && link == _query) {
        _search.clear();
        _changed('');
        FocusScope.of(context).unfocus();
      }
      await loadFeeds();
      if (mounted && ModalRoute.isCurrentOf(context) != false) {
        await openFeed(added!);
      }
    } finally {
      _adding = false;
    }
  }

  Future<void> _browse(PodcastCategory category) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PodcastCategoryPage(
          library: widget.library,
          category: category,
          region: _region,
        ),
      ),
    );
    if (mounted) loadFeeds();
  }

  Widget _heading(String title, {double top = 30, Widget? trailing}) => Padding(
    padding: EdgeInsets.fromLTRB(20, top, 20, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -.3,
              color: EchoColors.of(context).fg,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _spinner(String key) => Padding(
    key: ValueKey(key),
    padding: const EdgeInsets.symmetric(vertical: 28),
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

  /// 我的订阅：三列封面网格（宽屏五列）。
  Widget _grid(List<PodcastFeed> list) => LayoutBuilder(
    builder: (context, box) {
      const gap = 14.0, side = 20.0;
      // 平板横屏更宽，按约 130 一格排，和下方热门卡片一样大。
      final columns = box.maxWidth >= 900
          ? ((box.maxWidth - side * 2 + gap) / (124 + gap)).floor().clamp(5, 8)
          : box.maxWidth >= 600
          ? 5
          : 3;
      final width = (box.maxWidth - side * 2 - gap * (columns - 1)) / columns;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: side),
        child: Wrap(
          spacing: gap,
          runSpacing: 18,
          children: [
            for (final (i, feed) in list.indexed)
              StaggerIn(
                key: ValueKey(feed.id),
                order: i.clamp(0, 8),
                child: PodcastFeedTile(
                  feed: feed,
                  width: width,
                  onTap: () => openFeed(feed),
                ),
              ),
          ],
        ),
      );
    },
  );

  /// 热门推荐：点封面查看节目，未订阅时先展示订阅操作。
  Widget _recommended() {
    final top = _top;
    if (_topFailed) {
      return BroadcastFeedback(
        key: const ValueKey('top-failed'),
        context.l10n.podcastDirectoryUnavailable,
        onRetry: _loadTop,
      );
    }
    if (top == null) return _spinner('top-loading');
    const width = 132.0;
    final scale = MediaQuery.textScalerOf(context);
    return SizedBox(
      key: const ValueKey('top'),
      height: width + 14 + (scale.scale(13.5) * 1.3 + scale.scale(12) * 1.35),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: top.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) => PodcastShowCard(
          show: top[i],
          width: width,
          subscribed: subscribedFeed(top[i]) != null,
          onTap: () => openShow(top[i]),
        ),
      ),
    );
  }

  Widget _discover() {
    final l10n = context.l10n;
    return BroadcastCategoryGrid(
      groups: [
        (
          null,
          [
            for (final category in podcastCategories)
              (category.label(l10n), () => _browse(category)),
          ],
        ),
      ],
    );
  }

  Widget _searchResults(List<PodcastDirectoryShow>? results) => Swap(
    key: ValueKey(_query),
    resize: true,
    alignment: Alignment.topCenter,
    child: switch (results) {
      _ when _searching => _spinner('searching'),
      _ when _searchFailed => BroadcastFeedback(
        context.l10n.podcastDirectoryUnavailable,
        key: const ValueKey('failed'),
        onRetry: () => _searchFor(_query),
      ),
      final results? when results.isEmpty => BroadcastFeedback(
        context.l10n.searchNoResultsTitle(_query),
        key: const ValueKey('empty'),
        icon: Icons.search_rounded,
      ),
      final results? => BroadcastGroup(
        key: ValueKey(('results', _query)),
        inset: PodcastShowRow.textStart,
        children: [
          for (final show in results)
            PodcastShowRow(
              key: ValueKey(show.id),
              show: show,
              subscribed: subscribedFeed(show) != null,
              busy: subscribing(show),
              onTap: () => openShow(show),
              onSubscribe: () => subscribeShow(show),
            ),
        ],
      ),
      null => const SizedBox.shrink(key: ValueKey('idle')),
    },
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final list = feeds;
    final term = _query.toLowerCase();
    final link = _isLink;
    final matches = [
      for (final feed in list ?? const <PodcastFeed>[])
        if (term.isEmpty ||
            feed.title.toLowerCase().contains(term) ||
            feed.author.toLowerCase().contains(term))
          feed,
    ];
    final urls = {
      for (final feed in matches)
        if (feed.url.isNotEmpty) podcastUrlKey(feed.url),
    };
    final remaining = _results
        ?.where(
          (show) =>
              show.feedUrl.isEmpty ||
              !urls.contains(podcastUrlKey(show.feedUrl)),
        )
        .toList();
    _position.restore(
      context,
      link
          ? '${widget.memoryKey}/link'
          : '${widget.memoryKey}/${Uri.encodeComponent(term)}',
      ready: list != null && !_searching,
      persist: !link,
    );
    return ListView(
      controller: _position.controller,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        0,
        4,
        0,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: EchoSearchField(
            controller: _search,
            hint: l10n.podcastSearchHint,
            onChanged: _changed,
            onSubmitted: (value) {
              if (_isLink) {
                unawaited(add());
              } else if (_delay?.isActive == true || _searchFailed) {
                unawaited(_searchFor(value));
              }
            },
          ),
        ),
        if (feedsFailed)
          BroadcastFeedback(l10n.podcastSubscriptionsError, onRetry: loadFeeds),
        if (link)
          BroadcastLinkAction(
            label: _existingLink == null
                ? l10n.podcastLink
                : l10n.podcastOpenExisting,
            onTap: add,
          )
        else if (_query.isNotEmpty) ...[
          if (matches.isNotEmpty) ...[
            _heading(l10n.mySubscriptions, top: 24),
            _grid(matches),
          ],
          if (_query.length < 2)
            BroadcastFeedback(l10n.podcastMoreLetters)
          else if (matches.isEmpty || remaining?.isEmpty != true) ...[
            _heading(l10n.searchResults, top: matches.isEmpty ? 24 : 30),
            _searchResults(remaining),
          ],
        ] else ...[
          if (matches.isNotEmpty) ...[
            _heading(
              l10n.mySubscriptions,
              top: 24,
              trailing: Text(
                l10n.showsCount(matches.length),
                style: TextStyle(fontSize: 13, color: c.fg3),
              ),
            ),
            _grid(matches),
          ],
          _heading(l10n.podcastTop, top: matches.isEmpty ? 24 : 30),
          Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: _recommended(),
          ),
          _heading(l10n.podcastDiscover, top: 22),
          _discover(),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: TextButton(
                onPressed: add,
                child: Text(
                  l10n.addRssSubscription,
                  style: TextStyle(fontSize: 13.5, color: c.fg2),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
