import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/theme.dart';
import '../../l10n/localization.dart';
import 'settings_catalog.dart';
import 'settings_controller.dart';
import 'theme_mini_screen.dart';
import 'theme_preference.dart';

/// 「跟随系统 / 浅色 / 深色」三张小样，画的是应用此刻装配的色板（含插件配色）。
/// 定时打开时高亮此刻生效的那张并挂一个时钟角标；点任意一张会关掉定时，直接用这张。
class ThemeModeView extends StatelessWidget {
  const ThemeModeView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final c = EchoColors.of(context);
    final scheduled = s.flag('scheduledDark');
    final selected = scheduled
        ? (c.isDark ? ThemeChoice.dark : ThemeChoice.light)
        : ThemeChoice.of(s);
    final light = EchoPalettes.lightOf(context);
    final dark = EchoPalettes.darkOf(context);
    final hue = CoverTint.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final choice in ThemeChoice.values) ...[
            if (choice.index > 0) const SizedBox(width: 12),
            Expanded(
              child: _ThemeCard(
                label: settingValueLabel(
                  context.l10n,
                  ThemeChoice.key,
                  choice.stored,
                ),
                selected: choice == selected,
                scheduled: scheduled,
                screen: switch (choice) {
                  ThemeChoice.system => ThemeMiniScreen(
                    hue: hue,
                    palette: light,
                    split: dark,
                  ),
                  ThemeChoice.light => ThemeMiniScreen(
                    hue: hue,
                    palette: light,
                  ),
                  ThemeChoice.dark => ThemeMiniScreen(hue: hue, palette: dark),
                },
                onTap: () {
                  EchoHaptics.selectionClick(context);
                  s.setAll({
                    ThemeChoice.key: choice.stored,
                    'scheduledDark': false,
                  });
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.label,
    required this.selected,
    required this.scheduled,
    required this.screen,
    required this.onTap,
  });

  final String label;
  final bool selected, scheduled;
  final CustomPainter screen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final medium = Motion.of(context, Motion.medium);
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: Column(
          children: [
            AnimatedContainer(
              duration: medium,
              curve: Motion.emphasized,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  width: 2,
                  color: selected ? c.fg : c.fg.withValues(alpha: 0),
                ),
              ),
              child: AspectRatio(
                aspectRatio: .7,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.hair),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CustomPaint(painter: screen),
                      ),
                    ),
                    PositionedDirectional(
                      top: 6,
                      end: 6,
                      child: AnimatedScale(
                        scale: selected && scheduled ? 1 : 0,
                        duration: medium,
                        curve: Motion.springOf(context),
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: c.fg,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.schedule_rounded,
                            size: 13,
                            color: c.bg,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            AnimatedDefaultTextStyle(
              duration: medium,
              style: DefaultTextStyle.of(context).style.merge(
                TextStyle(
                  fontSize: 14,
                  height: 20 / 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? c.fg : c.fg2,
                ),
              ),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}
