import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

/// 目录加载状态。
enum CatalogLoad { idle, loading, ready, failed }

/// 耳机校正页的目录状态：当前来源、各来源的品牌表、搜索和各品牌的型号。
///
/// 品牌表按来源各读一次；搜索带防抖，切来源或改关键词后丢弃旧结果。
class HeadphoneBrowser extends ChangeNotifier {
  HeadphoneBrowser(this.catalog);

  final HeadphoneCatalog catalog;

  HeadphoneCatalogSource get source => _source;
  HeadphoneCatalogSource _source = HeadphoneCatalogSource.autoEq;

  final _shelves = {for (final s in HeadphoneCatalogSource.values) s: _Shelf()};
  final _products =
      <(HeadphoneCatalogSource, String), Future<List<HeadphoneProduct>>>{};

  List<HeadphoneBrand> brandsOf(HeadphoneCatalogSource s) =>
      _shelves[s]!.brands;
  List<HeadphoneBrand> get brands => brandsOf(_source);
  CatalogLoad get load => _shelves[_source]!.load;

  /// OPRA 刷新失败，正在用缓存。
  bool get cacheFallback => _shelves[_source]!.cacheFallback;

  int get modelCount => _shelves[_source]!.modelCount;
  List<HeadphoneBrand> get popular => _shelves[_source]!.popular;

  void setSource(HeadphoneCatalogSource s) {
    if (s == _source) return;
    _debounce?.cancel();
    _results = null;
    _source = s;
    unawaited(ensureBrands());
    if (_query.isNotEmpty) _runSearch();
    notifyListeners();
  }

  Future<void> ensureBrands({bool refresh = false}) async {
    final source = _source;
    final shelf = _shelves[source]!;
    if (shelf.load == CatalogLoad.loading) return;
    if (shelf.load == CatalogLoad.ready && !refresh) return;
    shelf.load = CatalogLoad.loading;
    notifyListeners();
    try {
      final result = await catalog.search(source, refresh: refresh);
      if (_disposed) return;
      shelf
        ..brands = _sorted(result.brands)
        ..cacheFallback = result.cacheFallback
        ..load = CatalogLoad.ready;
      shelf.names = {
        for (final b in shelf.brands) b.id: foldHeadphoneName(b.name),
      };
      shelf.modelCount = shelf.brands.fold(0, (sum, b) => sum + b.productCount);
      final ranked = [...shelf.brands]
        ..sort((a, b) {
          final byCount = b.productCount.compareTo(a.productCount);
          return byCount == 0 ? a.name.compareTo(b.name) : byCount;
        });
      shelf.popular = ranked.take(10).toList(growable: false);
      // 重新同步后各品牌的型号可能变了。
      if (refresh) _products.removeWhere((k, _) => k.$1 == source);
    } on Object catch (e) {
      debugPrint('读取耳机目录失败：$e');
      if (_disposed) return;
      // 刷新失败时保留已有的品牌表。
      shelf.load = shelf.brands.isEmpty
          ? CatalogLoad.failed
          : CatalogLoad.ready;
      if (shelf.brands.isNotEmpty) shelf.cacheFallback = true;
    }
    notifyListeners();
  }

  /// 品牌按字母排；非拉丁字母开头的放最后。
  static List<HeadphoneBrand> _sorted(List<HeadphoneBrand> brands) {
    final list = [...brands];
    list.sort((a, b) {
      final ga = brandLetter(a.name) == '#', gb = brandLetter(b.name) == '#';
      if (ga != gb) return ga ? 1 : -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return List.unmodifiable(list);
  }

  // ---- 搜索 ----

  String get query => _query;
  String _query = '';
  List<HeadphoneProduct>? _results;
  bool _searching = false;
  bool _searchFailed = false;
  int _generation = 0;
  Timer? _debounce;

  /// 型号结果；还没出结果时为 null。
  List<HeadphoneProduct>? get results => _results;
  bool get searching => _searching;
  bool get searchFailed => _searchFailed;

  set query(String value) {
    final q = value.trim();
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    _generation++;
    _results = null;
    if (q.isEmpty) {
      _searching = false;
      _searchFailed = false;
    } else {
      _searching = true;
      _searchFailed = false;
      _debounce = Timer(const Duration(milliseconds: 180), _runSearch);
    }
    notifyListeners();
  }

  /// 名字里含关键词的品牌，开头匹配的排前面。品牌表在本机过滤，打字即出。

  List<HeadphoneBrand> get brandMatches {
    final q = foldHeadphoneName(_query);
    if (q.isEmpty) return const [];
    final starts = <HeadphoneBrand>[], contains = <HeadphoneBrand>[];
    for (final b in brands) {
      final name = _shelves[_source]!.names[b.id]!;
      if (name.startsWith(q)) {
        starts.add(b);
        if (starts.length == 6) return starts;
      } else if (contains.length < 6 && name.contains(q)) {
        contains.add(b);
      }
    }
    return [...starts, ...contains].take(6).toList();
  }

  void retrySearch() {
    if (_query.isEmpty || _searching || !_searchFailed) return;
    unawaited(_runSearch());
  }

  Future<void> _runSearch() async {
    final gen = ++_generation;
    final source = _source, q = _query;
    _searching = true;
    _searchFailed = false;
    notifyListeners();
    try {
      final result = await catalog.search(source, query: q);
      if (_disposed || gen != _generation) return;
      _results = result.products;
    } on Object catch (e) {
      debugPrint('搜索耳机目录失败：$e');
      if (_disposed || gen != _generation) return;
      _results = const [];
      _searchFailed = true;
    }
    _searching = false;
    notifyListeners();
  }

  // ---- 品牌下的型号 ----

  /// 某品牌的全部型号，读过就留着；失败的下次重读。
  Future<List<HeadphoneProduct>> products(
    HeadphoneCatalogSource source,
    String brandId,
  ) {
    final key = (source, brandId);
    return _products[key] ??= catalog
        .search(source, brandId: brandId)
        .then((r) => r.products)
        .catchError((Object e) {
          _products.remove(key);
          throw e;
        });
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}

class _Shelf {
  List<HeadphoneBrand> brands = const [], popular = const [];
  Map<String, String> names = const {};
  int modelCount = 0;
  bool cacheFallback = false;
  CatalogLoad load = CatalogLoad.idle;
}

/// 品牌归到的索引字母；数字和其他文字归为「#」。
String brandLetter(String name) {
  final first = name.trimLeft();
  if (first.isEmpty) return '#';
  final ch = first[0].toUpperCase();
  return RegExp('[A-Z]').hasMatch(ch) ? ch : '#';
}

/// 比较用：小写并去掉空格和符号，「ath m50」能搜到「ATH-M50x」。
String foldHeadphoneName(String s) =>
    s.toLowerCase().replaceAll(_headphoneSeparators, '');

final _headphoneSeparators = RegExp(r'[\s\-_./·‐‑–]+');
