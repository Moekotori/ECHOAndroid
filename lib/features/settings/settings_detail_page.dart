import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'settings_catalog.dart';
import 'settings_scaffold.dart';
import 'settings_section.dart';

class SettingsDetailPage extends StatelessWidget {
  const SettingsDetailPage({super.key, required this.page, this.highlight});
  final SettingPage page;

  /// 从搜索结果进来时要定位并闪一下的行。
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final error = page.id == 'sound'
        ? PlayerScope.of(context).errorLabel(context.l10n)
        : null;
    return LargeTitleScaffold(
      title: page.title,
      settingsSection: page.id,
      largeTitle: !page.hero,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        SliverToBoxAdapter(
          child: Reveal(
            visible: error != null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 12, 32, 0),
              child: Text(
                error ?? '',
                style: TextStyle(
                  fontSize: 13,
                  height: 18 / 13,
                  color: EchoColors.of(context).isDark
                      ? const Color(0xFFFF6A6A)
                      : const Color(0xFFE03B3B),
                ),
              ),
            ),
          ),
        ),
        SliverList.builder(
          itemCount: page.sections.length,
          itemBuilder: (context, i) =>
              SettingSectionView(page: page, index: i, highlight: highlight),
        ),
      ],
    );
  }
}
