import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/page_surface.dart';
import '../../design/search_field.dart';
import '../../design/sort_motion.dart';
import '../../l10n/localization.dart';
import '../connect/pc_playback_route.dart';
import '../connect/connected_device.dart';
import '../player/player_controller.dart';
import 'library_browse.dart';
import 'library_browse_sheet.dart';
import 'track.dart';
import 'track_search.dart';
import 'track_tile.dart';

void openTrackSearch(
  BuildContext context,
  String title,
  List<Track> tracks,
  LibrarySource source,
) {
  Navigator.push(
    context,
    searchRoute(
      (_) => _TrackSearchPage(title: title, tracks: tracks, source: source),
    ),
  );
}

/// 搜索页的转场：原页面上淡入、轻轻下落，而不是整页从侧面推入。
Route<void> searchRoute(WidgetBuilder builder) => PageRouteBuilder<void>(
  transitionDuration: const Duration(milliseconds: 240),
  reverseTransitionDuration: const Duration(milliseconds: 180),
  pageBuilder: (context, _, _) => PageSurface(child: builder(context)),
  transitionsBuilder: (context, animation, _, child) {
    if (Motion.reduced(context)) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Motion.emphasized,
      reverseCurve: Motion.exit,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, -.015),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  },
);

class _TrackSearchPage extends StatefulWidget {
  const _TrackSearchPage({
    required this.title,
    required this.tracks,
    required this.source,
  });
  final String title;
  final List<Track> tracks;
  final LibrarySource source;

  @override
  State<_TrackSearchPage> createState() => _TrackSearchState();
}

class _TrackSearchState extends State<_TrackSearchPage>
    with SingleTickerProviderStateMixin {
  late final sortMotion = SortMotion(vsync: this);
  final index = TrackSearchIndex();
  final input = TextEditingController();
  var query = '';
  var terms = <String>[];
  var options = LibraryBrowse(BrowseSort.original);
  late List<Track> ordered = widget.tracks;
  late List<Track> visible = ordered;

  @override
  void initState() {
    super.initState();
    input.addListener(_inputChanged);
  }

  /// 输入法组字时不筛，免得拼音字母先把列表筛空再跳回来。
  void _inputChanged() {
    final value = input.value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    final next = value.text.trim();
    if (next == query) return;
    query = next;
    terms = searchTerms(next);
    setState(filter);
  }

  void filter() {
    visible = terms.isEmpty && !options.filtered
        ? ordered
        : [
            for (final track in ordered)
              if (options.matches(track) && index.matches(track, terms)) track,
          ];
  }

  void _clearFilters() => setState(() {
    options = options.withoutFilters();
    filter();
  });

  Future<void> browse() async {
    final next = await showLibraryBrowse(
      context,
      applied: options,
      sorts: [BrowseSort.original, ...BrowseSort.tracks],
      formats: libraryFormats,
      matchingCount: (draft) => ordered
          .where((t) => draft.matches(t) && index.matches(t, terms))
          .length,
    );
    if (next == null || !mounted) return;
    // 等弹层收起再换，重排完整露出来。
    await SortMotion.afterSheet(context);
    if (!mounted) return;
    sortMotion.capture(context);
    setState(() {
      if (options.sort != next.sort || options.descending != next.descending) {
        if (next.sort == BrowseSort.original) {
          ordered = next.descending
              ? widget.tracks.reversed.toList()
              : widget.tracks;
        } else {
          ordered = [...widget.tracks]..sort(next.compareTracks);
        }
      }
      options = next;
      filter();
    });
  }

  @override
  void dispose() {
    input.dispose();
    sortMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (widget.source.kind == SourceKind.pc &&
        !ConnectedDevice.of(context).sample) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(l10n.remoteConnectionInterrupted)),
      );
    }
    final player = PlayerScope.of(context);
    return Scaffold(
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
              child: Row(
                children: [
                  EchoIconButton(
                    icon: Icons.chevron_left_rounded,
                    iconSize: 32,
                    label: l10n.back,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: EchoSearchField(
                      controller: input,
                      hint: '${l10n.search} ${widget.title}',
                      autofocus: true,
                      maxLength: 256,
                    ),
                  ),
                  const SizedBox(width: 4),
                  LibraryBrowseButton(
                    options: options,
                    sorted: options.sort != BrowseSort.original,
                    onTap: browse,
                  ),
                ],
              ),
            ),
          ),
          if (options.filtered)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: FilteredResultSummary(
                status: l10n.trackCount(visible.length),
                options: options,
                clear: _clearFilters,
              ),
            ),
          Expanded(
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              child: visible.isEmpty
                  ? Align(
                      key: const ValueKey('empty'),
                      alignment: const Alignment(0, -.5),
                      child: query.isNotEmpty && !options.filtered
                          ? EchoEmptyState(
                              icon: Icons.search_rounded,
                              title: l10n.searchNoResultsTitle(query),
                              detail: l10n.searchNoResultsDetail,
                            )
                          : EchoEmptyState(
                              icon: options.filtered
                                  ? Icons.filter_list_rounded
                                  : Icons.music_off_outlined,
                              title: options.filtered
                                  ? l10n.noMatchingTracks
                                  : l10n.emptyHereTitle,
                              action: options.filtered
                                  ? l10n.clearFilters
                                  : null,
                              onAction: _clearFilters,
                            ),
                    )
                  : Stack(
                      key: const ValueKey('list'),
                      children: [
                        ListView.builder(
                          padding: EdgeInsets.only(
                            top: 4,
                            bottom: MediaQuery.paddingOf(context).bottom + 12,
                          ),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: visible.length,
                          itemExtent: TrackTile.extent,
                          itemBuilder: (context, i) {
                            final track = visible[i];
                            return SortSlot(
                              motion: sortMotion,
                              id: track,
                              child: TrackTile(
                                track: track,
                                isCurrent: player.track == track,
                                playing: player.playing,
                                onTap: () => playFromLibrary(
                                  context,
                                  widget.source.kind,
                                  track,
                                  visible,
                                  startIndex: i,
                                ),
                              ),
                            );
                          },
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: SortGhosts(motion: sortMotion),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
