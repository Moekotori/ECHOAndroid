import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/pressable.dart';
import '../../design/sheet_frame.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/swap.dart';
import 'library_browse.dart';
import '../../l10n/localization.dart';

List<String> _filters(LibraryBrowse options, AppLocalizations l) => [
  if (options.favorites) l.favoritesOnly,
  if (options.length case final length?) length.label(l),
  if (options.formats.isNotEmpty) options.formats.join(' / '),
];

class LibraryBrowseButton extends StatelessWidget {
  const LibraryBrowseButton({
    super.key,
    required this.options,
    required this.sorted,
    required this.onTap,
  });
  final LibraryBrowse options;
  final bool sorted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final order = sorted || options.descending;
    return MergeSemantics(
      child: Semantics(
        value: [
          if (order) options.sort.label(l),
          if (order) options.descending ? l.descending : l.ascending,
          ..._filters(options, l),
        ].join(' · '),
        child: EchoIconButton(
          icon: !order
              ? Icons.swap_vert_rounded
              : options.descending
              ? Icons.arrow_downward_rounded
              : Icons.arrow_upward_rounded,
          label: l.sortAndFilter,
          onTap: onTap,
        ),
      ),
    );
  }
}

/// A separate clear target keeps the applied sort, direction, and query.
class LibraryFilterTag extends StatelessWidget {
  const LibraryFilterTag({
    super.key,
    required this.options,
    required this.clear,
  });
  final LibraryBrowse options;
  final VoidCallback clear;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final filters = _filters(options, l);
    if (filters.isEmpty) return const SizedBox.shrink();
    final label = filters.length > 1
        ? l.libraryFilterCount(options.activeFilters)
        : options.formats.length > 1
        ? '${options.formats.first} +${options.formats.length - 1}'
        : filters.single;
    return Pressable(
      semanticLabel: l.itemSummary(l.clearFilters, filters.join(' · ')),
      onTap: clear,
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.fg.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.fg,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(Icons.close_rounded, size: 15, color: c.fg2),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FilteredResultSummary extends StatelessWidget {
  const FilteredResultSummary({
    super.key,
    required this.status,
    required this.options,
    required this.clear,
  });
  final String status;
  final LibraryBrowse options;
  final VoidCallback clear;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      status,
      style: TextStyle(fontSize: 12.5, color: EchoColors.of(context).fg3),
    );
    if (!options.filtered) return text;
    return Row(
      children: [
        Flexible(child: text),
        const SizedBox(width: 10),
        Flexible(
          flex: 2,
          child: LibraryFilterTag(options: options, clear: clear),
        ),
      ],
    );
  }
}

Future<LibraryBrowse?> showLibraryBrowse(
  BuildContext context, {
  required LibraryBrowse applied,
  bool showFilters = true,
  bool showFavorites = true,
  required List<BrowseSort> sorts,
  required List<String> formats,
  int Function(LibraryBrowse)? matchingCount,
}) => showEchoSheet<LibraryBrowse>(
  context,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .86,
    ),
    child: _BrowseSheet(
      applied: applied,
      showFilters: showFilters,
      showFavorites: showFavorites,
      sorts: sorts,
      formats: formats,
      matchingCount: matchingCount,
    ),
  ),
);

/// 页边距与 [SheetFrame] 的标题对齐。
const _inset = 24.0;
const _gap = 6.0;

/// 未选中的格子、开关槽和收藏行共用的浅底，比页面灰更轻，铺满一屏也不闷。
Color _well(EchoColors c) =>
    c.isDark ? const Color(0xFF26262D) : const Color(0xFFF3F3F6);

class _BrowseSheet extends StatefulWidget {
  const _BrowseSheet({
    required this.applied,
    required this.showFilters,
    required this.showFavorites,
    required this.matchingCount,
    required this.sorts,
    required this.formats,
  });
  final LibraryBrowse applied;
  final bool showFilters, showFavorites;
  final List<BrowseSort> sorts;
  final List<String> formats;
  final int Function(LibraryBrowse)? matchingCount;

  @override
  State<_BrowseSheet> createState() => _BrowseSheetState();
}

class _BrowseSheetState extends State<_BrowseSheet> {
  late var draft = LibraryBrowse.copy(widget.applied);
  late int? matchCount = widget.matchingCount?.call(draft);
  void updateFilter(VoidCallback update) => setState(() {
    update();
    matchCount = widget.matchingCount?.call(draft);
  });

  /// 排序和格式都排成四列，常用项正好铺满两行。
  static const _sortLimit = 8;
  static const _quickFormats = 8;
  late bool allFormats = widget.formats
      .skip(_quickFormats)
      .any(draft.formats.contains);

  late bool allSorts = widget.sorts.indexOf(widget.applied.sort) >= _sortLimit;
  Iterable<BrowseSort> get sorts => allSorts
      ? widget.sorts
      : [
          ...widget.sorts.take(_sortLimit),
          if (widget.sorts.indexOf(draft.sort) >= _sortLimit) draft.sort,
        ];

  late final _initial = LibraryBrowse(widget.sorts.first).snapshot();
  bool get isInitial => draft.snapshot() == _initial;

  void pickSort(BrowseSort sort) => setState(() {
    if (draft.sort == sort) {
      draft.descending = !draft.descending;
    } else {
      draft.sort = sort;
      if (!widget.showFilters && sort == BrowseSort.modified) {
        draft.descending = true;
      }
    }
  });

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final formats = allFormats
        ? widget.formats
        : widget.formats.take(_quickFormats);
    return SheetFrame(
      title: l10n.sort,
      action: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: _DirectionSwitch(
          descending: draft.descending,
          onChanged: (value) => setState(() => draft.descending = value),
        ),
      ),
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(_inset, 2, _inset, 14),
            child: AnimatedSize(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.emphasized,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Grid(
                    columns: 4,
                    children: [
                      for (final sort in sorts)
                        _Option(
                          label:
                              !widget.showFilters && sort == BrowseSort.modified
                              ? l10n.playlistRecentlyModified
                              : sort.label(l10n),
                          selected: draft.sort == sort,
                          direction: draft.sort == sort
                              ? draft.descending
                              : null,
                          onTap: () => pickSort(sort),
                        ),
                    ],
                  ),
                  if (widget.sorts.length > _sortLimit)
                    Align(
                      alignment: Alignment.centerRight,
                      child: _QuietAction(
                        label: allSorts
                            ? l10n.collapseSort
                            : l10n.moreSortOptions,
                        chevron: allSorts ? .5 : 0,
                        onTap: () => setState(() => allSorts = !allSorts),
                      ),
                    ),
                  if (widget.showFilters) ...[
                    const SizedBox(height: 18),
                    _SectionTitle(
                      l10n.filters,
                      trailing: draft.filtered
                          ? _QuietAction(
                              label: l10n.clearFilterCount(draft.activeFilters),
                              onTap: () => updateFilter(
                                () => draft = draft.withoutFilters(),
                              ),
                            )
                          : null,
                    ),
                    if (widget.showFavorites)
                      _FavoritesRow(
                        value: draft.favorites,
                        onChanged: (value) =>
                            updateFilter(() => draft.favorites = value),
                      ),
                    _Caption(
                      l10n.fileFormatMultiple,
                      trailing: widget.formats.length > _quickFormats
                          ? _QuietAction(
                              label: allFormats
                                  ? l10n.collapseFormats
                                  : l10n.allFormatCount(widget.formats.length),
                              chevron: allFormats ? .5 : 0,
                              onTap: () =>
                                  setState(() => allFormats = !allFormats),
                            )
                          : null,
                    ),
                    _Grid(
                      columns: 4,
                      children: [
                        for (final format in formats)
                          _Option(
                            label: format,
                            selected: draft.formats.contains(format),
                            onTap: () => updateFilter(() {
                              if (!draft.formats.remove(format)) {
                                draft.formats.add(format);
                              }
                            }),
                          ),
                      ],
                    ),
                    _Caption(l10n.duration),
                    _Grid(
                      columns: TrackLength.values.length,
                      children: [
                        for (final length in TrackLength.values)
                          _Option(
                            label: length.label(l10n),
                            selected: draft.length == length,
                            onTap: () => updateFilter(
                              () => draft.length = draft.length == length
                                  ? null
                                  : length,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        Container(
          height: .5,
          margin: const EdgeInsets.symmetric(horizontal: 20),
          color: c.line,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(_inset - 8, 8, 20, 0),
          child: Row(
            children: [
              Pressable(
                onTap: isInitial
                    ? null
                    : () => updateFilter(() {
                        draft = LibraryBrowse(widget.sorts.first);
                        allFormats = false;
                      }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 10,
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: Motion.of(context, Motion.fast),
                    style: DefaultTextStyle.of(context).style.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: isInitial ? c.fg3 : c.fg2,
                    ),
                    child: Text(l10n.reset),
                  ),
                ),
              ),
              const Spacer(),
              if (matchCount case final count?) ...[
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.fast),
                  child: _Count(
                    l10n.trackCount(count),
                    key: ValueKey(count),
                    empty: count == 0,
                  ),
                ),
                const SizedBox(width: 14),
              ],
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: c.fg,
                  foregroundColor: c.bg,
                  elevation: 0,
                  minimumSize: const Size(72, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  shape: const StadiumBorder(),
                  textStyle: DefaultTextStyle.of(
                    context,
                  ).style.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(context, draft),
                child: Text(l10n.apply),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 32,
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: EchoColors.of(context).fg,
              fontSize: 16,
              height: 22 / 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class _Caption extends StatelessWidget {
  const _Caption(this.text, {this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 6),
    child: SizedBox(
      height: 24,
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: EchoColors.of(context).fg3,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

/// 升序 / 降序两段小开关，滑块在两段之间移动。
class _DirectionSwitch extends StatelessWidget {
  const _DirectionSwitch({required this.descending, required this.onChanged});
  final bool descending;
  final ValueChanged<bool> onChanged;

  static const _cell = 56.0;
  static const _height = 28.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final duration = Motion.of(context, Motion.medium);
    Widget cell(bool value, IconData icon, String label) {
      final on = descending == value;
      return Semantics(
        button: true,
        selected: on,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(value),
          child: SizedBox(
            width: _cell,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 12, color: on ? c.fg : c.fg3),
                const SizedBox(width: 2),
                AnimatedDefaultTextStyle(
                  duration: duration,
                  style: DefaultTextStyle.of(context).style.copyWith(
                    fontSize: 12,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                    color: on ? c.fg : c.fg3,
                  ),
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      height: _height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _well(c),
        borderRadius: BorderRadius.circular(_height / 2),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: duration,
            curve: Motion.emphasized,
            alignment: descending
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: Container(
              width: _cell,
              decoration: BoxDecoration(
                color: c.isDark ? const Color(0xFF3C3C45) : Colors.white,
                borderRadius: BorderRadius.circular(_height / 2),
                boxShadow: c.isDark
                    ? null
                    : const [
                        BoxShadow(
                          color: Color(0x14000000),
                          blurRadius: 6,
                          offset: Offset(0, 1),
                        ),
                      ],
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              cell(false, Icons.arrow_upward_rounded, l10n.ascending),
              cell(true, Icons.arrow_downward_rounded, l10n.descending),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuietAction extends StatelessWidget {
  const _QuietAction({required this.label, required this.onTap, this.chevron});
  final String label;
  final VoidCallback onTap;

  /// 给出时在文字后放一个下箭头，值是旋转圈数（展开时 0.5）。
  final double? chevron;

  @override
  Widget build(BuildContext context) {
    final color = EchoColors.of(context).fg2;
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (chevron case final turns?)
              AnimatedRotation(
                turns: turns,
                duration: Motion.of(context, Motion.medium),
                curve: Motion.emphasized,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: color,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FavoritesRow extends StatelessWidget {
  const _FavoritesRow({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Pressable(
        onTap: () => onChanged(!value),
        child: Container(
          height: 46,
          padding: const EdgeInsets.only(left: 14, right: 8),
          decoration: BoxDecoration(
            color: _well(c),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              SwapIcon(
                value ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 17,
                color: value ? c.liked : c.fg2,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.favoritesOnly,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: c.fg,
                  ),
                ),
              ),
              EchoSwitch(
                value: value,
                onChanged: onChanged,
                activeColor: c.fg,
                compact: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 底栏的曲目数：数字用正文色加粗，单位淡一档。
class _Count extends StatelessWidget {
  const _Count(this.text, {super.key, required this.empty});
  final String text;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final base = TextStyle(
      fontSize: 13,
      color: c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final number = RegExp(r'\d[\d,.\u00a0\u202f]*').firstMatch(text);
    if (number == null) return Text(text, style: base);
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: text.substring(0, number.start)),
          TextSpan(
            text: number.group(0),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: empty ? c.fg3 : c.fg,
            ),
          ),
          TextSpan(text: text.substring(number.end)),
        ],
      ),
    );
  }
}

/// 等宽网格：每行固定列数，选项对齐成格子，不会剩一个孤零零地换行。
class _Grid extends StatelessWidget {
  const _Grid({required this.columns, required this.children});
  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth - _gap * (columns - 1)) / columns;
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.selected,
    required this.onTap,
    this.direction,
  });

  final String label;
  final bool selected;

  /// 选中的排序项显示方向箭头；null 表示不显示。
  final bool? direction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final duration = Motion.of(context, Motion.fast);
    final ink = selected ? c.bg : c.fg2;
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOut,
          height: 33,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? c.fg : _well(c),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: duration,
                    style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                      color: ink,
                      fontSize: 12.5,
                      letterSpacing: .2,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                    child: Text(label, maxLines: 1),
                  ),
                  if (direction case final descending?) ...[
                    const SizedBox(width: 2),
                    AnimatedRotation(
                      turns: descending ? .5 : 0,
                      duration: Motion.of(context, Motion.medium),
                      curve: Motion.emphasized,
                      child: Icon(
                        Icons.arrow_upward_rounded,
                        size: 12,
                        color: ink,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
