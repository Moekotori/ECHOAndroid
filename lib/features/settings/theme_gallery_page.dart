import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/theme_preset_catalog.dart';
import '../../design/theme_presets.dart';
import '../../l10n/localization.dart';
import '../plugins/plugin_appearance.dart';
import '../plugins/plugin_controller.dart';
import 'settings_controller.dart';
import 'settings_scaffold.dart';
import 'theme_mini_screen.dart';

/// 主题配色：按 PC 端的分组平铺全部预设，小样画此刻明暗下的那一侧，点选即生效。
class ThemeGalleryPage extends StatelessWidget {
  const ThemeGalleryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final current = s.text(ThemePreset.key);
    final pluginActive =
        PluginScope.maybeOf(context)?.activeAppearance(AppearanceKind.theme) !=
        null;
    final brightness = c.brightness;

    Widget tile(ThemePreset? preset) => _PresetTile(
      label: themePresetName(l10n, preset?.id ?? ''),
      palette:
          preset?.colors(brightness) ??
          (brightness == Brightness.dark ? EchoColors.dark : EchoColors.light),
      selected: (preset?.id ?? '') == current,
      onTap: () {
        HapticFeedback.selectionClick();
        s.set(ThemePreset.key, preset?.id ?? '');
      },
    );

    final groups = [
      (null, <ThemePreset?>[null]),
      for (final family in ThemeFamily.values)
        (
          family,
          <ThemePreset?>[
            for (final p in themePresets)
              if (p.family == family) p,
          ],
        ),
    ];

    return LargeTitleScaffold(
      readableWidth: false,
      title: l10n.themeGallery,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        if (pluginActive)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                l10n.themeGalleryPluginActive,
                style: TextStyle(fontSize: 13, color: c.fg3),
              ),
            ),
          ),
        for (final (family, presets) in groups)
          if (presets.isNotEmpty) ...[
            if (family != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 2),
                  child: Text(
                    _familyLabel(l10n, family),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: c.fg3,
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              sliver: SliverGrid.count(
                crossAxisCount: 3,
                crossAxisSpacing: 12,
                mainAxisSpacing: 14,
                childAspectRatio: .56,
                children: [for (final p in presets) tile(p)],
              ),
            ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

String _familyLabel(AppLocalizations l, ThemeFamily family) => switch (family) {
  ThemeFamily.gradient => l.themeFamilyGradient,
  ThemeFamily.clean => l.themeFamilyClean,
  ThemeFamily.soft => l.themeFamilySoft,
  ThemeFamily.paper => l.themeFamilyPaper,
  ThemeFamily.night => l.themeFamilyNight,
  ThemeFamily.studio => l.themeFamilyStudio,
  ThemeFamily.expressive => l.themeFamilyExpressive,
};

/// 设置行右侧显示的当前主题名。
String themePresetName(AppLocalizations l, String id) => switch (id) {
  'classic' => l.themePresetClassic,
  'sunsetCassette' => l.themePresetSunsetCassette,
  'tidalGlass' => l.themePresetTidalGlass,
  'midnightFM' => l.themePresetMidnightFM,
  'yokko' => l.themePresetYokko,
  'tapeDeck' => l.themePresetTapeDeck,
  'polarNight' => l.themePresetPolarNight,
  'phosphor' => l.themePresetPhosphor,
  'blueprint' => l.themePresetBlueprint,
  'inkWash' => l.themePresetInkWash,
  'echoTwilight' => l.themePresetEchoTwilight,
  'sakuraMilk' => l.themePresetSakuraMilk,
  'peachSoda' => l.themePresetPeachSoda,
  'mintCandy' => l.themePresetMintCandy,
  'berryDream' => l.themePresetBerryDream,
  'matchaCream' => l.themePresetMatchaCream,
  'lemonMochi' => l.themePresetLemonMochi,
  'cottonCloud' => l.themePresetCottonCloud,
  'melonCream' => l.themePresetMelonCream,
  'seaSaltJelly' => l.themePresetSeaSaltJelly,
  'caramelPudding' => l.themePresetCaramelPudding,
  'neonCandy' => l.themePresetNeonCandy,
  'childrenDoodle' => l.themePresetChildrenDoodle,
  'wisteriaBubble' => l.themePresetWisteriaBubble,
  'strawberryCookie' => l.themePresetStrawberryCookie,
  'graphiteAurora' => l.themePresetGraphiteAurora,
  'amberNoir' => l.themePresetAmberNoir,
  'oceanStudio' => l.themePresetOceanStudio,
  'rosewoodVinyl' => l.themePresetRosewoodVinyl,
  'shibuyaNight' => l.themePresetShibuyaNight,
  'kyotoKurenai' => l.themePresetKyotoKurenai,
  'ukiyoIndigo' => l.themePresetUkiyoIndigo,
  'fujiSnow' => l.themePresetFujiSnow,
  'matsuriLantern' => l.themePresetMatsuriLantern,
  'ginzaNoir' => l.themePresetGinzaNoir,
  'frostJazz' => l.themePresetFrostJazz,
  'celadonPorcelain' => l.themePresetCeladonPorcelain,
  'polarDaybreak' => l.themePresetPolarDaybreak,
  'plumVelvet' => l.themePresetPlumVelvet,
  'midnightCopper' => l.themePresetMidnightCopper,
  'taroBunny' => l.themePresetTaroBunny,
  'milkTeaBear' => l.themePresetMilkTeaBear,
  'ramuneGlass' => l.themePresetRamuneGlass,
  'pistachioMousse' => l.themePresetPistachioMousse,
  'sakuraWagashi' => l.themePresetSakuraWagashi,
  'kamakuraHydrangea' => l.themePresetKamakuraHydrangea,
  'ruriKintsugi' => l.themePresetRuriKintsugi,
  'hinokiRyokan' => l.themePresetHinokiRyokan,
  'nightGlass' => l.themePresetNightGlass,
  'boneIron' => l.themePresetBoneIron,
  'harborLamp' => l.themePresetHarborLamp,
  'ashRose' => l.themePresetAshRose,
  'minimal' => l.themePresetMinimal,
  'ceramicBlue' => l.themePresetCeramicBlue,
  'tundraLime' => l.themePresetTundraLime,
  'lunarOrange' => l.themePresetLunarOrange,
  _ => l.themePresetDefault,
};

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.label,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final EchoColors palette;
  final bool selected;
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
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  width: 1.5,
                  color: selected ? c.fg : c.fg.withValues(alpha: 0),
                ),
              ),
              child: AspectRatio(
                aspectRatio: .7,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: c.hair),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: CustomPaint(
                      painter: ThemeMiniScreen(
                        hue: CoverTint.of(context),
                        palette: palette,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                height: 18 / 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? c.fg : c.fg2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
