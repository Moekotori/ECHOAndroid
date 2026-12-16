import 'package:material_ui/material_ui.dart';

/// 全局搜索里的「功能」结果：一个应用入口，用名称和同义词匹配。
@immutable
class SearchShortcut {
  const SearchShortcut({
    required this.label,
    required this.icon,
    required this.onOpen,
    this.keywords = const [],
  });

  final String label;
  final IconData icon;

  /// 中英文同义词，例如电台的 `radio`、`FM`、「广播」。
  final List<String> keywords;

  /// 在搜索页的上下文里打开：推入页面、弹出选项或切换标签。
  final void Function(BuildContext context) onOpen;

  /// 每个词都要出现在名称或某个同义词里。
  bool matches(List<String> terms) {
    final words = [label, ...keywords].map((w) => w.toLowerCase()).toList();
    return terms.every((t) => words.any((w) => w.contains(t)));
  }
}
