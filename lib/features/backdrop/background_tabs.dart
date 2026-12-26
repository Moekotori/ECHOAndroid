import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/echo_icons.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'app_background.dart';

/// 「显示在」：底栏的四个标签原样排成一排，点一下开关该标签的背景。
/// 开着的图标和名字是正文色、下面一粒小圆点；关着的淡下去。
class BackgroundTabsRow extends StatelessWidget {
  const BackgroundTabsRow({super.key});

  static final _tabs =
      <(String Function(AppLocalizations), Widget Function(Color))>[
        ((l) => l.home, (c) => EchoGlyph.echo(color: c, size: 24)),
        ((l) => l.library, (c) => EchoGlyph.library(color: c, size: 24)),
        ((l) => l.link, (c) => Icon(Icons.devices_rounded, color: c, size: 23)),
        (
          (l) => l.settings,
          (c) => Icon(Icons.settings_outlined, color: c, size: 24),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final settings = SettingsScope.of(context);
    final fast = Motion.of(context, Motion.fast);
    final allOff = !backgroundTabKeys.any(settings.flag);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final key = backgroundTabKeys[i];
                      final on = settings.flag(key);
                      final color = on ? c.fg : c.fg3;
                      final label = _tabs[i].$1(l10n);
                      return Pressable(
                        scale: .92,
                        semanticLabel: label,
                        onTap: () {
                          EchoHaptics.selectionClick(context);
                          settings.set(key, !on);
                        },
                        child: Semantics(
                          toggled: on,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              children: [
                                AnimatedOpacity(
                                  duration: fast,
                                  opacity: on ? 1 : .55,
                                  child: _tabs[i].$2(color),
                                ),
                                const SizedBox(height: 6),
                                AnimatedDefaultTextStyle(
                                  duration: fast,
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 16 / 12,
                                    color: color,
                                    fontWeight: on
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                  child: Text(label, maxLines: 1),
                                ),
                                const SizedBox(height: 6),
                                AnimatedScale(
                                  duration: fast,
                                  curve: Motion.emphasized,
                                  scale: on ? 1 : 0,
                                  child: Container(
                                    width: 4,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: c.fg,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
          // 全关时背景在哪儿都看不到，原地说一句，免得以为背景坏了。
          AnimatedSize(
            duration: fast,
            curve: Motion.emphasized,
            child: allOff
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                    child: Text(
                      l10n.backgroundAllTabsOff,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: c.fg2),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
