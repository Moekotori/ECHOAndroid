import 'package:material_ui/material_ui.dart';

/// 设置标签内的导航入口。子页面里的入口行通过它推入下一级页面。
class SettingsNav extends InheritedWidget {
  const SettingsNav({super.key, required this.open, required super.child});

  final void Function(String pageId, {String? rowId}) open;

  static SettingsNav of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsNav>()!;

  @override
  bool updateShouldNotify(SettingsNav old) => old.open != open;
}
