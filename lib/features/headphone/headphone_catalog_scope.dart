import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

/// 目录接口由应用装配处给出：Android 用原生目录，样例模式用样例目录。
class HeadphoneCatalogScope extends InheritedWidget {
  const HeadphoneCatalogScope({
    super.key,
    required this.catalog,
    required super.child,
  });

  final HeadphoneCatalog? catalog;

  static HeadphoneCatalog? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<HeadphoneCatalogScope>()
      ?.catalog;

  @override
  bool updateShouldNotify(HeadphoneCatalogScope old) => old.catalog != catalog;
}
