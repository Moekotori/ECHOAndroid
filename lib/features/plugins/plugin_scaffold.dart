import 'package:material_ui/material_ui.dart';

import '../settings/settings_scaffold.dart';

/// Nested routes need their own Material text defaults and ink surface.
class PluginScaffold extends StatelessWidget {
  const PluginScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.onBack,
    this.largeTitle = true,
  });
  final String title;
  final List<Widget> slivers;
  final VoidCallback? onBack;

  /// 页面自己画标题区时传 false，顶栏小标题等它滚走后再淡入。
  final bool largeTitle;

  @override
  Widget build(BuildContext context) => Material(
    // 底色由 LargeTitleScaffold 的 PageSurface 画，自定义背景下也能透出。
    type: MaterialType.transparency,
    child: LargeTitleScaffold(
      title: title,
      slivers: slivers,
      onBack: onBack,
      largeTitle: largeTitle,
    ),
  );
}

/// 插件页的正文：一列内容，左右各留 16。
class PluginBody extends StatelessWidget {
  const PluginBody({
    super.key,
    required this.children,
    this.top = 20,
    this.sliver = true,
  });
  final List<Widget> children;
  final double top;

  /// 为 false 时返回普通盒子，放进 [Swap] 这类盒子动画里换态。
  final bool sliver;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: EdgeInsets.fromLTRB(16, top, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return sliver ? SliverToBoxAdapter(child: body) : body;
  }
}
