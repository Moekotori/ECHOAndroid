import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'broadcast_screens.dart';
import 'broadcast_widgets.dart';
import 'podcast_directory.dart';
import 'podcast_tiles.dart';

/// 一个分类的热门播客：按榜单顺序列出。点一行订阅并进入节目，行尾只订阅。
class PodcastCategoryPage extends StatefulWidget {
  const PodcastCategoryPage({
    super.key,
    required this.library,
    required this.category,
    required this.region,
  });

  final BroadcastLibrary library;
  final PodcastCategory category;
  final String region;

  @override
  State<PodcastCategoryPage> createState() => _PodcastCategoryPageState();
}

class _PodcastCategoryPageState extends State<PodcastCategoryPage>
    with PodcastSubscribing {
  List<PodcastDirectoryShow>? _shows;
  bool _failed = false;

  @override
  BroadcastLibrary get podcastLibrary => widget.library;

  @override
  void initState() {
    super.initState();
    loadFeeds();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _failed = false;
      _shows = null;
    });
    try {
      final shows = await widget.library.topPodcasts(
        genre: widget.category.genre,
        country: widget.region,
      );
      if (mounted) setState(() => _shows = shows);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final shows = _shows;
    return BroadcastScreen(
      title: widget.category.label(l10n),
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          4,
          0,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          // 加载、失败、空态与列表之间淡入淡出，高度一起过渡。
          Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: _failed
                ? BroadcastFeedback(
                    key: const ValueKey('failed'),
                    l10n.podcastDirectoryUnavailable,
                    onRetry: _load,
                  )
                : shows == null
                ? Padding(
                    key: const ValueKey('loading'),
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
                  )
                : shows.isEmpty
                ? BroadcastFeedback(
                    key: const ValueKey('empty'),
                    l10n.libraryNoEntries,
                  )
                : BroadcastGroup(
                    key: const ValueKey('list'),
                    inset: PodcastShowRow.textStart,
                    children: [
                      for (final show in shows)
                        PodcastShowRow(
                          key: ValueKey(show.id),
                          show: show,
                          subscribed: subscribedFeed(show) != null,
                          busy: subscribing(show),
                          onTap: () => openShow(show),
                          onSubscribe: () => subscribeShow(show),
                          showGenre: false,
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
