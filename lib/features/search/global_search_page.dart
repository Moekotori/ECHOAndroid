import 'package:material_ui/material_ui.dart';

import '../../design/remembered_scroll.dart';

import '../../design/empty_state.dart';
import '../../design/page_memory.dart';

import '../../design/search_field.dart';
import '../../l10n/localization.dart';
import '../library/ios_collection_page.dart';
import '../library/ios_library_model.dart';
import '../library/ios_track_tile.dart';
import '../library/track.dart';
import 'global_search.dart';

/// iOS 从 Files 已导入的曲目中检索，无曲库时仅展示功能和设置。
class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({super.key, required this.sections, this.library});
  final GlobalSearchSections sections;
  final IosLibraryModel? library;

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  final _input = TextEditingController();
  var _query = '';
  late final _memory = PageMemory.maybeOf(context);
  final _position = RememberedScroll();
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _query = _memory?.read<String>('global-search/query') ?? '';
    _input.text = _query;
    _restored = _query.isNotEmpty;
    _input.addListener(() {
      final value = _input.value;
      // 输入法组字时不搜，免得拼音字母闪出一堆结果。
      if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
      final term = value.text.trim();
      if (term != _query) {
        _memory?.write('global-search/query', term);
        setState(() => _query = term);
      }
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library ?? IosLibraryScope.maybeOf(context);
    if (widget.library == null) return _results(context, library);
    return ListenableBuilder(
      listenable: widget.library!,
      builder: (_, _) => _results(context, library),
    );
  }

  IosTrackIndex? _lastIndex;
  String? _lastQuery;
  List<Track> _tracks = const [];

  Widget _results(BuildContext context, IosLibraryModel? library) {
    final l10n = context.l10n;
    final slivers = <Widget>[...widget.sections.slivers(context, _query)];
    if (library != null && _query.isNotEmpty) {
      final terms = _query.toLowerCase().split(RegExp(r'\s+'));
      if (_lastIndex != library.index || _lastQuery != _query) {
        _lastIndex = library.index;
        _lastQuery = _query;
        _tracks = library.index.search(terms);
      }
      final tracks = _tracks;
      final playlists = library.playlists.where((p) {
        final name = (p['name'] as String).toLowerCase();
        return terms.every(name.contains);
      }).toList();
      Widget heading(String title) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
      );
      if (playlists.isNotEmpty) {
        slivers.add(heading(l10n.playlists));
        slivers.add(
          SliverList.builder(
            itemCount: playlists.length,
            itemBuilder: (_, i) =>
                IosPlaylistTile(library: library, playlist: playlists[i]),
          ),
        );
      }
      if (tracks.isNotEmpty) {
        slivers.add(heading(l10n.tracks));
        slivers.add(
          SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (context, i) => IosTrackTile(
              track: tracks[i],
              onTap: () => playIosQueue(context, tracks, i),
            ),
          ),
        );
      }
    }
    _position.restore(context, 'global-search/${Uri.encodeComponent(_query)}');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: EchoSearchField(
            controller: _input,
            hint: library == null
                ? l10n.searchSettingsAndActions
                : l10n.globalSearchHint,
            autofocus: !_restored,
            maxLength: 256,
          ),
        ),
      ),
      body: CustomScrollView(
        controller: _position.controller,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          ...slivers,
          if (_query.isNotEmpty && slivers.isEmpty)
            EchoEmptyState(
              icon: Icons.search_rounded,
              title: l10n.searchNoResultsTitle(_query),
              detail: l10n.searchNoResultsDetail,
            ).sliver(),
        ],
      ),
    );
  }
}
