import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';

/// 曲库页顶部的标签，声明顺序即默认顺序。
///
/// [view] 是样例/电脑曲库页 [LibraryPage] 的视图编号（0 曲目、1 专辑、2 艺人、
/// 3 文件夹、4 歌单、5 流派、6 乐队），该页没有的标签为空；[kind] 是本机曲库页的分类。
enum LibraryTab {
  tracks(0, LocalCollectionKind.songs),
  playlists(4, LocalCollectionKind.playlists),
  albums(1, LocalCollectionKind.albums),
  artists(2, LocalCollectionKind.artists),
  genres(5, LocalCollectionKind.genres),
  folders(3, LocalCollectionKind.folders),
  bands(6, LocalCollectionKind.bands),
  liked(null, LocalCollectionKind.liked);

  const LibraryTab(this.view, this.kind);
  final int? view;
  final LocalCollectionKind kind;

  String label(AppLocalizations l10n) => switch (this) {
    tracks => l10n.tracks,
    playlists => l10n.playlists,
    albums => l10n.albums,
    artists => l10n.libraryArtists,
    genres => l10n.libraryGenres,
    folders => l10n.folders,
    bands => l10n.libraryBands,
    liked => l10n.libraryFavorites,
  };
}

/// 用户在设置里排的标签顺序和隐藏项，存成两个逗号分隔的字符串。流派默认隐藏。
///
/// 存档里不认识的名字丢掉；缺的标签（例如新版本加的）插在默认顺序里它前一个标签之后。
/// 全部被隐藏时当作都不隐藏，曲库页总有标签可显示。
@immutable
class LibraryTabLayout {
  const LibraryTabLayout._(this.order, this.hidden);

  static const orderKey = 'libraryTabs';
  static const hiddenKey = 'libraryTabsOff';
  static final defaultOrder = LibraryTab.values.map((t) => t.name).join(',');
  static final defaultHidden = LibraryTab.genres.name;

  factory LibraryTabLayout.of(SettingsController s) =>
      LibraryTabLayout.parse(s.text(orderKey), s.text(hiddenKey));

  /// 没有设置作用域时（单独测试曲库页）用默认布局。
  static LibraryTabLayout maybeOf(BuildContext context) =>
      switch (SettingsScope.maybeOf(context)) {
        final s? => LibraryTabLayout.of(s),
        null => LibraryTabLayout.parse(defaultOrder, defaultHidden),
      };

  factory LibraryTabLayout.parse(String order, String hidden) {
    final names = LibraryTab.values.asNameMap();
    final tabs = <LibraryTab>[
      for (final name in order.split(',')) ?names[name.trim()],
    ];
    final ordered = {...tabs}.toList();
    for (final (i, tab) in LibraryTab.values.indexed) {
      if (ordered.contains(tab)) continue;
      final before = LibraryTab.values.take(i).toList().reversed;
      final anchor = before
          .map(ordered.indexOf)
          .firstWhere((at) => at >= 0, orElse: () => -1);
      ordered.insert(anchor + 1, tab);
    }
    final off = {for (final name in hidden.split(',')) ?names[name.trim()]};
    return LibraryTabLayout._(
      List.unmodifiable(ordered),
      Set.unmodifiable(off.length >= ordered.length ? <LibraryTab>{} : off),
    );
  }

  final List<LibraryTab> order;
  final Set<LibraryTab> hidden;

  List<LibraryTab> get visible => [
    for (final tab in order)
      if (!hidden.contains(tab)) tab,
  ];

  /// 某个曲库页能显示的标签；那一页的标签都被关掉时显示它全部的标签。
  List<LibraryTab> visibleWhere(bool Function(LibraryTab) supported) {
    final shown = visible.where(supported).toList();
    return shown.isNotEmpty ? shown : order.where(supported).toList();
  }

  bool shown(LibraryTab tab) => !hidden.contains(tab);

  /// 只剩一个显示的标签时不能再关。
  bool canHide(LibraryTab tab) => hidden.contains(tab) || visible.length > 1;

  /// 把第 [from] 个标签挪到第 [to] 个（移走后的位置）。
  Map<String, Object> moved(int from, int to) {
    if (from == to || from < 0 || to < 0) return const {};
    if (from >= order.length || to >= order.length) return const {};
    final next = [...order];
    next.insert(to, next.removeAt(from));
    return {orderKey: next.map((t) => t.name).join(',')};
  }

  Map<String, Object> toggled(LibraryTab tab) {
    final next = {...hidden};
    if (!next.remove(tab)) {
      if (!canHide(tab)) return const {};
      next.add(tab);
    }
    return {
      hiddenKey: [
        for (final t in order)
          if (next.contains(t)) t.name,
      ].join(','),
    };
  }
}
