import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_haptics.dart';
import '../../design/empty_state.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/theme_preset_catalog.dart';
import '../../design/theme_presets.dart';
import '../../l10n/localization.dart';
import '../plugins/plugin_appearance.dart';
import '../plugins/plugin_controller.dart';
import 'settings_controller.dart';
import 'settings_scaffold.dart';
import 'theme_mini_screen.dart';

/// 主题配色：按 PC 端的分组平铺全部预设，小样画此刻明暗下的那一侧，点选即生效。
class ThemeGalleryPage extends StatefulWidget {
  const ThemeGalleryPage({super.key});

  @override
  State<ThemeGalleryPage> createState() => _ThemeGalleryPageState();
}

class _ThemeGalleryPageState extends State<ThemeGalleryPage> {
  final _search = TextEditingController();
  static final _spacing = RegExp(r'[\s_-]+');

  String _term(String value) => value.toLowerCase().replaceAll(_spacing, '');

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final current = s.text(ThemePreset.key);
    final plugins = PluginScope.maybeOf(context);
    final pluginActive =
        plugins?.activeAppearance(AppearanceKind.theme) != null;
    final query = _term(_search.text);
    final selected = ThemePreset.byId(current);

    EchoColors palette(ThemePreset? preset) =>
        preset?.colors(c.brightness) ??
        (c.isDark ? EchoColors.dark : EchoColors.light);

    void choose(ThemePreset? preset) {
      FocusScope.of(context).unfocus();
      final id = preset?.id ?? '';
      if (id == current) return;
      EchoHaptics.selectionClick(context);
      s.set(ThemePreset.key, id);
    }

    final groups = <(String, List<ThemePreset?>)>[];
    ThemePreset? spring;
    for (final family in ThemeFamily.values) {
      final label = _familyLabel(l10n, family);
      final wholeFamily =
          query.isEmpty ||
          _term(label).contains(query) ||
          family.name.contains(query);
      bool matches(String id) =>
          wholeFamily ||
          _term(themePresetName(l10n, id)).contains(query) ||
          _term(id).contains(query) ||
          (id == 'echo.spring-chime' && '新春新年春节春節春铃贺岁春鈴賀歲'.contains(query));
      final presets = <ThemePreset?>[
        if (family == ThemeFamily.clean && matches('')) null,
        for (final preset in themePresets)
          if (preset.family == family && matches(preset.id)) preset,
      ];
      final feature = presets.indexWhere((p) => p?.id == 'echo.spring-chime');
      if (feature >= 0) spring = presets.removeAt(feature);
      if (presets.isNotEmpty) groups.add((label, presets));
    }

    return LargeTitleScaffold(
      readableWidth: false,
      title: l10n.themeGallery,
      settingsSection: 'appearance',
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: EchoSearchField(
              controller: _search,
              hint: l10n.themeFind,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        if (pluginActive)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    l10n.themeGalleryPluginActive,
                    style: TextStyle(fontSize: 13, color: c.fg2),
                  ),
                  TextButton(
                    onPressed: () =>
                        plugins!.selectAppearance(AppearanceKind.theme, null),
                    child: Text(l10n.themeUseBuiltIn),
                  ),
                ],
              ),
            ),
          ),
        if (query.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 16, 0),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: current == 'echo.spring-chime'
                        ? const SpringArt('peek', width: 46, height: 54)
                        : CustomPaint(
                            size: const Size(38, 54),
                            painter: ThemeMiniScreen(
                              hue: CoverTint.of(context),
                              palette: palette(selected),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.themeCurrent,
                          style: TextStyle(fontSize: 12, color: c.fg3),
                        ),
                        Text(
                          themePresetName(l10n, current),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: c.fg,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (current.isNotEmpty)
                    TextButton(
                      onPressed: () => choose(null),
                      child: Text(l10n.backgroundTuneReset),
                    ),
                ],
              ),
            ),
          ),
        if (spring case final preset?)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: _SpringPreview(
                    selected: current == preset.id,
                    onTap: () => choose(preset),
                  ),
                ),
              ),
            ),
          ),
        if (groups.isEmpty && spring == null)
          EchoEmptyState(
            title: l10n.searchNoResultsTitle(_search.text.trim()),
            detail: l10n.searchNoResultsDetail,
            action: l10n.clearSearch,
            onAction: () {
              FocusScope.of(context).unfocus();
              setState(_search.clear);
            },
          ).sliver(),
        for (final (label, presets) in groups) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 2),
              child: Text(
                label,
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
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.crossAxisExtent;
                final scale = MediaQuery.textScalerOf(context);
                final tileMin = 96 * (scale.scale(13) / 13).clamp(1, 1.6);
                final columns = ((width + 12) / (tileMin + 12)).floor().clamp(
                  2,
                  8,
                );
                final tileWidth = (width - (columns - 1) * 12) / columns;
                return SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 14,
                    mainAxisExtent:
                        tileWidth / .7 + 8 + scale.scale(13) * 18 / 13,
                  ),
                  itemCount: presets.length,
                  itemBuilder: (_, index) {
                    final preset = presets[index];
                    return _PresetTile(
                      label: themePresetName(l10n, preset?.id ?? ''),
                      palette: palette(preset),
                      selected: (preset?.id ?? '') == current,
                      onTap: () => choose(preset),
                    );
                  },
                );
              },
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
  'echo.spring-chime' => l.themePresetSpringChime,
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

/// 与主题包使用同一幅窄屏卷轴和六色样本。这里点按只选择主题。
class _SpringPreview extends StatelessWidget {
  const _SpringPreview({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final label = context.l10n.themePresetSpringChime;
    return Semantics(
      selected: selected,
      button: true,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        scale: .98,
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: const AspectRatio(
                aspectRatio: 1536 / 562,
                child: SpringArt(
                  'spring-scroll',
                  night: 'moon-scroll',
                  fit: BoxFit.fill,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 9, 4, 1),
              child: Row(
                children: [
                  if (selected) ...[
                    Icon(
                      Icons.check_circle_rounded,
                      color: c.accent ?? c.fg,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: c.fg,
                      ),
                    ),
                  ),
                  for (final color in const [
                    0xffbd264b,
                    0xffed6179,
                    0xffffc487,
                    0xfffff1ec,
                    0xffa99bdd,
                    0xff1e1b31,
                  ])
                    Container(
                      margin: const EdgeInsetsDirectional.only(start: 4),
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(color),
                        border: Border.all(color: c.line),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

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
