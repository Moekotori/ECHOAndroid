import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../l10n/localization.dart';
import '../settings/settings_rows.dart';
import '../settings/settings_scaffold.dart';
import '../settings/settings_section.dart';
import 'license_catalog.dart';
import 'license_text_page.dart';

/// 「设置 → 关于 → 开源许可」：先列随应用打包的音频组件、数据与歌词引擎，再列 Flutter 与各依赖包。
/// 点一项进入[许可全文](license_text_page.dart)。
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key, required this.android});

  /// 是否列出只随 Android 原生播放器打包的音频组件。
  final bool android;

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

class _LicensesPageState extends State<LicensesPage> {
  late final _catalog = loadLicenseCatalog(android: widget.android);

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return LargeTitleScaffold(
      title: l10n.openSourceLicenses,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        SliverToBoxAdapter(
          child: FutureBuilder(
            future: _catalog,
            builder: (context, snapshot) => AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              switchInCurve: Curves.easeOutCubic,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, ?current],
              ),
              child: switch (snapshot) {
                AsyncSnapshot(:final data?) => Column(
                  key: const ValueKey('list'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (data.bundled.isNotEmpty)
                      _Group(
                        title: l10n.licensesBundled,
                        components: data.bundled,
                      ),
                    if (data.packages.isNotEmpty)
                      _Group(
                        title: l10n.licensesPackages,
                        components: data.packages,
                      ),
                  ],
                ),
                AsyncSnapshot(hasError: true) => Padding(
                  key: const ValueKey('error'),
                  padding: const EdgeInsets.fromLTRB(32, 96, 32, 0),
                  child: Text(
                    l10n.libraryActionFailed,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: c.fg2),
                  ),
                ),
                _ => Padding(
                  key: const ValueKey('loading'),
                  padding: const EdgeInsets.only(top: 96),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: c.fg3,
                      ),
                    ),
                  ),
                ),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.components});
  final String title;
  final List<LicensedComponent> components;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                height: 18 / 13,
                fontWeight: FontWeight.w500,
                color: c.fg2,
              ),
            ),
          ),
          SettingsCard(
            children: [
              for (final (i, component) in components.indexed)
                SettingRowFrame(
                  first: i == 0,
                  inset: 16,
                  child: PressHighlight(
                    semanticLabel: component.name,
                    onTap: () => Navigator.of(context).push(
                      CupertinoPageRoute<void>(
                        builder: (_) => LicenseTextPage(component: component),
                      ),
                    ),
                    child: SettingRowBody(
                      label: component.name,
                      sub: component.license,
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: c.fg3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
