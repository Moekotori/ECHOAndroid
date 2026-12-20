part of 'unified_search_page.dart';

const _previewSize = 4;
const _pageSize = 50;

typedef _LoadWindow = Future<_SearchWindow> Function(int cursor, int limit);
typedef _SearchWindow = ({List<_SearchRow> rows, int? next});

class _SearchSection {
  _SearchSection(this.key, this.load);

  final Object key;
  final _LoadWindow load;
  final rows = <_SearchRow>[];
  final ids = <Object>{};
  final ends = <int, int?>{};

  ({List<_SearchRow> rows, int index, int? next})? queueAt(Track track) {
    final index = rows.indexWhere((row) => identical(row.track, track));
    if (index < 0) return null;
    final start = rows.length <= 200 ? 0 : (index - 50).clamp(0, index);
    final end = ends.keys.lastWhere((end) => end <= start + 200);
    return (
      rows: rows.sublist(start, end),
      index: index - start,
      next: ends[end],
    );
  }

  int? next;
  int restoreCount = 0;
  bool loading = true;
  bool expanded = false;
  bool failed = false;

  /// 「加载更多」追加的行错开淡入。
  final reveal = AppendReveal();

  bool get hasContent => rows.isNotEmpty || failed || next != null;
}

typedef _SearchGroup = ({String title, _SearchSection section});

class _SearchRow {
  const _SearchRow(
    this.id,
    this.title, {
    this.subtitle = '',
    this.cover,
    this.track,
    this.cloud,
    required this.icon,
    this.onTap,
  });

  final Object id;
  final String title, subtitle;
  final CoverArt? cover;
  final Track? track;
  final CloudEntry? cloud;
  final IconData icon;
  final void Function(BuildContext)? onTap;
}

extension _SearchResults on _SearchState {
  List<Widget> _historySlivers(BuildContext context) {
    final l = context.l10n;
    return [
      SliverToBoxAdapter(
        child: _SearchHeading(
          title: l.searchRecent,
          action: TextButton(
            onPressed: () => unawaited(_changeHistory(clear: true)),
            child: Text(l.searchClearHistory),
          ),
        ),
      ),
      SliverList.builder(
        itemCount: _recent.length,
        itemBuilder: (context, index) {
          final term = _recent[index];
          return ListTile(
            leading: const Icon(Icons.history_rounded),
            title: Text(term, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => _useRecent(term),
            trailing: IconButton(
              icon: const Icon(Icons.close_rounded, size: 18),
              tooltip: l.remove,
              onPressed: () => unawaited(_changeHistory(remove: term)),
            ),
          );
        },
      ),
    ];
  }

  Widget _groupSliver(
    BuildContext context,
    _SearchGroup group, {
    required bool standalone,
  }) {
    final l = context.l10n;
    final section = group.section;
    final rows = section.rows;
    final count = section.expanded
        ? rows.length
        : rows.length.clamp(0, _previewSize);
    return SliverMainAxisGroup(
      key: ValueKey(section.key),
      slivers: [
        SliverToBoxAdapter(child: _SearchHeading(title: group.title)),
        SliverList.builder(
          itemCount: count,
          itemBuilder: (context, index) =>
              section.reveal.wrap(index, _resultTile(context, rows[index])),
        ),
        if (section.failed)
          SliverToBoxAdapter(
            child: ListTile(
              title: Text(l.searchSourceFailed),
              trailing: TextButton(
                onPressed: () => _retry(section),
                child: Text(l.retry),
              ),
            ),
          )
        else if (!section.loading &&
            (count < rows.length || section.next != null) &&
            (standalone || section.expanded))
          SliverPageLoader(
            key: ValueKey((section, section.next, section.expanded)),
            load: () => _more(section),
          )
        else if (!section.loading &&
            (count < rows.length || section.next != null))
          SliverToBoxAdapter(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 12),
                child: TextButton.icon(
                  onPressed: () => _more(section),
                  icon: const Icon(Icons.expand_more_rounded, size: 18),
                  label: Text(l.loadMore),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _resultTile(BuildContext context, _SearchRow row) {
    final colors = Theme.of(context).colorScheme;
    final action = row.onTap;
    return ListTile(
      leading: SizedBox.square(
        dimension: 40,
        child: switch (row.cover) {
          final cover? => CoverImage(cover, radius: 8),
          null => DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(row.icon, size: 21, color: colors.onSurfaceVariant),
          ),
        },
      ),
      title: _highlight(row.title, colors.primary),
      subtitle: row.subtitle.isEmpty
          ? null
          : _highlight(row.subtitle, colors.primary),
      onTap: action == null
          ? null
          : () {
              _focus.unfocus();
              _playRequest++;
              unawaited(_changeHistory(record: _query));
              action(context);
            },
    );
  }

  Widget _highlight(String value, Color color) {
    final hits = _matches?.allMatches(value).toList() ?? const <RegExpMatch>[];
    if (hits.isEmpty) {
      return Text(value, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    var start = 0;
    final spans = <TextSpan>[];
    for (final hit in hits) {
      if (hit.start > start) {
        spans.add(TextSpan(text: value.substring(start, hit.start)));
      }
      spans.add(
        TextSpan(
          text: value.substring(hit.start, hit.end),
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
      );
      start = hit.end;
    }
    if (start < value.length) spans.add(TextSpan(text: value.substring(start)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _SearchHeading extends StatelessWidget {
  const _SearchHeading({required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        ?action,
      ],
    ),
  );
}
