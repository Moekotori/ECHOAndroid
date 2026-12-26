import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/echo_switch.dart';
import '../../design/frosted_header.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/segmented_switch.dart';
import '../../design/stagger.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_options.dart';
import '../settings/local_audio_capabilities.dart';
import '../settings/playback_dsp_settings.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart' show settingsAccent;
import '../settings/settings_section.dart' show Reveal;
import '../settings/sound_audition_sheet.dart';
import 'brand_index.dart';
import 'correction_graph.dart';
import 'correction_motion.dart';
import 'correction_response.dart';
import 'headphone_brand_page.dart';
import 'headphone_browser.dart';
import 'headphone_catalog_scope.dart';
import 'headphone_hero.dart';
import 'headphone_pick.dart';
import 'headphone_preset_sheet.dart';
import 'headphone_rows.dart';
import '../../design/search_field.dart';
import '../../design/page_surface.dart';
import '../../design/glass.dart';

const _searchExtent = 64.0;

/// 耳机校正页：上面是当前耳机和校正曲线，下面在 AutoEq / OPRA 两个目录里找型号。
///
/// 找品牌有三条路：打字即时过滤品牌、常用品牌一键进入、全部品牌配右侧字母索引。
/// 设置存档持有选择与开关；本页持有目录状态、曲线动画和滚动。
class HeadphoneCorrectionPage extends StatefulWidget {
  const HeadphoneCorrectionPage({super.key});

  @override
  State<HeadphoneCorrectionPage> createState() =>
      _HeadphoneCorrectionPageState();
}

class _HeadphoneCorrectionPageState extends State<HeadphoneCorrectionPage>
    with SingleTickerProviderStateMixin {
  late final _motion = CorrectionMotion(this);
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _listKey = GlobalKey();
  final _sourceKey = GlobalKey();
  final _scrubberOn = ValueNotifier(false);
  final _frost = FrostController();
  HeadphoneBrowser? _browser;
  SettingsController? _settings;
  BrandIndex? _index;
  List<HeadphoneBrand>? _indexed;
  double? _lastStrength;

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      _browser?.query = _search.text;
      _updateScrubber();
    });
    _scroll
      ..addListener(_updateScrubber)
      ..addListener(() => _frost.update(_scroll.offset));
    _focus.addListener(() {
      if (_focus.hasFocus) _pinSearch();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings = SettingsScope.read(context);
    _motion.reduced = Motion.reduced(context);
    final catalog = HeadphoneCatalogScope.of(context);
    if (_browser == null && catalog != null) {
      _browser = HeadphoneBrowser(catalog)..addListener(_onBrowser);
      _browser!.ensureBrands();
    }
  }

  @override
  void dispose() {
    // 离开页面时不能停在「按住对比」状态。
    _settings?.headphoneAuditionBypass = false;
    _browser
      ?..removeListener(_onBrowser)
      ..dispose();
    _motion.dispose();
    _scroll.dispose();
    _search.dispose();
    _focus.dispose();
    _scrubberOn.dispose();
    _frost.dispose();
    super.dispose();
  }

  void _onBrowser() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrubber());
  }

  RenderSliver? _sliver(GlobalKey key) {
    final ro = key.currentContext?.findRenderObject();
    return ro is RenderSliver && ro.attached ? ro : null;
  }

  /// 全部品牌滚进屏幕上半部分后才露出字母索引。
  void _updateScrubber() {
    final list = _sliver(_listKey);
    if (list == null || _search.text.trim().isNotEmpty || !_scroll.hasClients) {
      _scrubberOn.value = false;
      return;
    }
    final start = list.constraints.precedingScrollExtent;
    final view = _scroll.position.viewportDimension;
    _scrubberOn.value = _scroll.offset > start - view * .35;
  }

  void _jumpToLetter(String letter) {
    final list = _sliver(_listKey);
    final offset = _index?.offsets[letter];
    if (list == null || offset == null) return;
    final p = _scroll.position;
    _scroll.jumpTo(
      (list.constraints.precedingScrollExtent + offset - _searchExtent).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      ),
    );
  }

  /// 点进搜索框时把它推到顶上，下面留出结果的位置。
  void _pinSearch() {
    final source = _sliver(_sourceKey);
    if (source == null) return;
    final top =
        source.constraints.precedingScrollExtent +
        source.geometry!.scrollExtent;
    if (_scroll.offset < top) {
      _scroll.animateTo(
        top,
        duration: Motion.of(context, Motion.medium),
        curve: Motion.emphasized,
      );
    }
  }

  /// 应用后回到顶部，让曲线变化被看到。
  void _afterApply() {
    if (!mounted) return;
    _focus.unfocus();
    final s = SettingsScope.read(context);
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: Motion.of(context, Motion.slow),
        curve: Motion.emphasized,
      );
    }
    showEchoToast(
      context,
      context.l10n.hpApplied(s.text('headphone')),
      icon: Icons.headphones_rounded,
      detail: s.text('headphonePresetAttribution'),
    );
  }

  Future<void> _openBrand(HeadphoneBrand brand) async {
    final browser = _browser;
    if (browser == null) return;
    _focus.unfocus();
    final applied = await openHeadphoneBrand(
      context,
      browser: browser,
      source: browser.source,
      brand: brand,
    );
    if (applied) _afterApply();
  }

  Future<void> _openProduct(HeadphoneProduct product) async {
    _focus.unfocus();
    if (await showHeadphonePresetSheet(context, product: product)) {
      _afterApply();
    }
  }

  void _pickRecent(HeadphonePick pick) {
    final s = SettingsScope.read(context);
    if (pick.preset.id == s.text('headphonePresetId') &&
        s.flag('headphoneOn')) {
      _openProduct(
        HeadphoneProduct(
          id: pick.preset.id,
          name: pick.product,
          brand: pick.brand,
          subtype: pick.subtype,
          presets: [pick.preset],
        ),
      );
      return;
    }
    if (s.flag('haptics')) EchoHaptics.mediumImpact(context);
    applyHeadphonePick(s, pick);
    _afterApply();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final pad = MediaQuery.paddingOf(context);
    final accent = settingsAccent(context);
    final on = s.flag('headphoneOn');
    final bypassed = localDspBypassed(s);
    final holding = s.headphoneAuditionBypass;
    final active = on && !bypassed;
    final pick = currentHeadphonePick(s);
    final configuration = s.text('headphoneConfiguration');
    final curve = CorrectionCurve.parse(configuration);
    final info = _heroInfo(l10n, s, pick, curve);
    final strength = curve?.supportsStrength == true
        ? headphoneCorrectionStrength(s)
        : null;
    final effective = effectiveHeadphoneConfiguration(s) ?? configuration;
    final response = correctionResponseOf(effective);
    final strengthChanged = _lastStrength != null && _lastStrength != strength;
    _lastStrength = strength;

    final flat = holding || response == null;
    _motion
      ..setTarget(
        flat ? flatCorrection : response,
        markers: flat ? const [] : correctionMarkers(configuration),
        immediate: strengthChanged,
      )
      ..setLit(active && !holding);

    final browser = _browser;
    final query = _search.text.trim();
    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Reveal(
          visible: bypassed,
          child: _BypassNotice(
            text: l10n.effectsBypassedNotice,
            action: l10n.disableBitPerfect,
            onAction: () => s.set('bitPerfect', false),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: StaggerIn(
          order: 0,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: HeadphoneHero(
              info: info,
              motion: _motion,
              accent: accent,
              active: active,
              holding: holding,
              haptics: s.flag('haptics'),
              strength: strength,
              preampDb: curve == null
                  ? null
                  : curve.preampDb * ((strength ?? 100) / 100),
              filterCount: curve?.bands.length,
              onStrengthChanged: (value) => s.set('headphoneStrength', value),
              onHold: (v) => s.headphoneAuditionBypass = v && active,
              onAudition: supportsSoundAudition
                  ? () => openSoundAudition(
                      context,
                      PlayerOptionsScope.maybeOf(context),
                      headphoneOnly: true,
                    )
                  : null,
            ),
          ),
        ),
      ),
      if (browser != null) ...[
        SliverToBoxAdapter(
          key: _sourceKey,
          child: StaggerIn(order: 1, child: _SourceBlock(browser: browser)),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _SearchHeader(
            child: EchoSearchField(
              controller: _search,
              focusNode: _focus,
              hint: l10n.hpSearchHint,
            ),
          ),
        ),
        ...query.isEmpty
            ? _browseSlivers(context, browser, s, pick, accent)
            : _searchSlivers(context, browser, s, accent),
      ] else
        SliverToBoxAdapter(child: HpMessage(title: l10n.hpUnsupported)),
      // 搜索时结果可能很短，留出空间让搜索框能推到顶上。
      SliverToBoxAdapter(
        child: SizedBox(
          height:
              pad.bottom +
              32 +
              (query.isEmpty ? 0 : MediaQuery.sizeOf(context).height * .6),
        ),
      ),
    ];

    return PageSurface(
      child: Column(
        children: [
          SizedBox(height: pad.top),
          // 内容滚到页头下面后渐显一道细线。
          FrostedBar(
            frost: _frost,
            child: _Header(
              title: l10n.headphoneCorrection,
              value: on,
              enabled: !bypassed,
              onChanged: (v) {
                if (v && info == null) {
                  showEchoToast(context, l10n.hpPickFirst);
                  _pinSearch();
                  return;
                }
                s.set('headphoneOn', v);
              },
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                CustomScrollView(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: slivers,
                ),
                if (_index case final index? when index.letters.length > 1)
                  Positioned(
                    right: 2,
                    top: _searchExtent + 8,
                    bottom: 16,
                    child: Center(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _scrubberOn,
                        builder: (context, visible, child) => IgnorePointer(
                          ignoring: !visible,
                          child: AnimatedOpacity(
                            opacity: visible ? 1 : 0,
                            duration: Motion.of(context, Motion.medium),
                            child: child,
                          ),
                        ),
                        child: AlphaScrubber(
                          letters: index.letters,
                          haptics: s.flag('haptics'),
                          label: l10n.hpScrubberLabel,
                          onLetter: _jumpToLetter,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  HeroInfo? _heroInfo(
    AppLocalizations l10n,
    SettingsController s,
    HeadphonePick? pick,
    CorrectionCurve? curve,
  ) {
    if (pick != null) {
      final kind = headphoneKind(pick.subtype);
      return (
        title: pick.product,
        eyebrow: [
          pick.brand,
          if (kind != null) headphoneKindLabel(l10n, kind),
        ].join(' · '),
        byline: [
          pick.preset.author,
          if (pick.preset.details case final d? when d.isNotEmpty) d,
        ].join(' · '),
        source: pick.source,
      );
    }
    final id = s.text('headphonePresetId');
    if (id.isNotEmpty && curve != null) {
      return (
        title: s.text('headphone'),
        eyebrow: null,
        byline: s.text('headphonePresetAttribution'),
        source: id.startsWith('opra:')
            ? HeadphoneCatalogSource.opra
            : HeadphoneCatalogSource.autoEq,
      );
    }
    // 早期版本只存了型号名，打开时仍在生效。
    if (s.flag('headphoneOn')) {
      return (
        title: s.text('headphone'),
        eyebrow: null,
        byline: null,
        source: HeadphoneCatalogSource.autoEq,
      );
    }
    return null;
  }

  List<Widget> _browseSlivers(
    BuildContext context,
    HeadphoneBrowser browser,
    SettingsController s,
    HeadphonePick? pick,
    Color accent,
  ) {
    final l10n = context.l10n;
    if (browser.brands.isEmpty) {
      _index = null;
      return [
        SliverToBoxAdapter(
          child: switch (browser.load) {
            CatalogLoad.failed => HpMessage(
              title: l10n.hpLoadFailed,
              action: l10n.hpRetry,
              onAction: () => browser.ensureBrands(refresh: true),
            ),
            CatalogLoad.ready => HpMessage(title: l10n.hpBrandEmpty),
            _ => const Padding(
              padding: EdgeInsets.only(top: 8),
              child: SkeletonRows(count: 7),
            ),
          },
        ),
      ];
    }
    if (!identical(_indexed, browser.brands)) {
      _indexed = browser.brands;
      _index = BrandIndex(browser.brands);
    }
    final index = _index!;
    final recent = headphoneRecent(s);
    final currentBrand = pick != null && pick.source == browser.source
        ? pick.brand
        : null;
    final currentId = s.text('headphonePresetId');
    return [
      if (recent.isNotEmpty)
        SliverToBoxAdapter(
          child: StaggerIn(
            order: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HpSectionLabel(l10n.hpRecent),
                SizedBox(
                  height: 100,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: recent.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, i) => _RecentCard(
                      pick: recent[i],
                      current: recent[i].preset.id == currentId,
                      accent: accent,
                      onTap: () => _pickRecent(recent[i]),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: StaggerIn(
          order: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HpSectionLabel(l10n.hpPopularBrands),
              SizedBox(
                height: 96,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: browser.popular.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, i) {
                    final b = browser.popular[i];
                    return _BrandCard(
                      brand: b,
                      current: b.name == currentBrand,
                      accent: accent,
                      onTap: () => _openBrand(b),
                    );
                  },
                ),
              ),
              HpSectionLabel(l10n.hpAllBrands(browser.brands.length)),
            ],
          ),
        ),
      ),
      SliverVariedExtentList.builder(
        key: _listKey,
        itemCount: index.items.length,
        itemExtentBuilder: (i, _) =>
            i < index.items.length ? index.extentOf(i) : null,
        itemBuilder: (context, i) {
          final item = index.items[i];
          if (item.letter case final letter?) return LetterRow(letter);
          final brand = item.brand!;
          return BrandRow(
            brand: brand,
            current: brand.name == currentBrand,
            accent: accent,
            onTap: () => _openBrand(brand),
          );
        },
      ),
    ];
  }

  List<Widget> _searchSlivers(
    BuildContext context,
    HeadphoneBrowser browser,
    SettingsController s,
    Color accent,
  ) {
    final l10n = context.l10n;
    final query = _search.text.trim();
    final brands = browser.brandMatches;
    final results = browser.results;
    final currentId = s.text('headphonePresetId');
    final pick = currentHeadphonePick(s);
    final other = browser.source == HeadphoneCatalogSource.autoEq
        ? HeadphoneCatalogSource.opra
        : HeadphoneCatalogSource.autoEq;
    final waiting = browser.searching && (results == null || results.isEmpty);
    final empty =
        brands.isEmpty && !browser.searching && (results?.isEmpty ?? true);
    return [
      if (brands.isNotEmpty) ...[
        SliverToBoxAdapter(child: HpSectionLabel(l10n.hpBrandsSection)),
        SliverList.builder(
          itemCount: brands.length,
          itemBuilder: (context, i) => BrandRow(
            brand: brands[i],
            query: query,
            current:
                pick != null &&
                pick.source == browser.source &&
                pick.brand == brands[i].name,
            accent: accent,
            onTap: () => _openBrand(brands[i]),
          ),
        ),
      ],
      if (waiting || (results?.isNotEmpty ?? false))
        SliverToBoxAdapter(child: HpSectionLabel(l10n.hpModelsSection)),
      if (waiting)
        const SliverToBoxAdapter(child: SkeletonRows(count: 3, monogram: false))
      else if (results != null && results.isNotEmpty)
        SliverList.builder(
          itemCount: results.length,
          itemBuilder: (context, i) => ProductRow(
            product: results[i],
            currentPresetId: currentId,
            accent: accent,
            showBrand: true,
            query: query,
            onTap: () => _openProduct(results[i]),
          ),
        ),
      if (browser.searchFailed)
        SliverToBoxAdapter(
          child: HpMessage(
            title: l10n.hpLoadFailed,
            action: l10n.hpRetry,
            onAction: browser.retrySearch,
          ),
        )
      else if (empty)
        SliverToBoxAdapter(
          child: HpMessage(
            title: l10n.hpNoResults(query),
            detail: l10n.hpNoResultsDetail,
            action: isIosAudioHost
                ? l10n.clearSearch
                : l10n.hpSearchOther(other.label),
            onAction: isIosAudioHost
                ? _search.clear
                : () => browser.setSource(other),
          ),
        ),
    ];
  }
}

/// 来源切换和目录状态一行。
class _SourceBlock extends StatelessWidget {
  const _SourceBlock({required this.browser});
  final HeadphoneBrowser browser;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final sources = HeadphoneCatalogSource.values;
    final opra = browser.source == HeadphoneCatalogSource.opra;
    final (key, status) = switch (browser.load) {
      CatalogLoad.loading || CatalogLoad.idle => (
        'loading',
        _StatusLine(
          leading: SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.5, color: c.fg3),
          ),
          text: opra ? l10n.hpOpraLoading : '',
        ),
      ),
      CatalogLoad.failed => (
        'failed',
        _StatusLine(
          leading: Icon(Icons.error_outline_rounded, size: 14, color: _warn(c)),
          text: l10n.hpLoadFailed,
          color: _warn(c),
          action: l10n.hpRetry,
          onAction: () => browser.ensureBrands(refresh: true),
        ),
      ),
      _ when browser.cacheFallback => (
        'cache',
        _StatusLine(
          leading: Icon(Icons.wifi_off_rounded, size: 14, color: _warn(c)),
          text: l10n.hpOpraCache,
          color: _warn(c),
          action: l10n.hpRetry,
          onAction: () => browser.ensureBrands(refresh: true),
        ),
      ),
      _ => (
        'ready${browser.source.id}',
        _StatusLine(
          leading: Icon(Icons.check_rounded, size: 14, color: c.fg3),
          text: opra
              ? l10n.hpOpraStatus(browser.modelCount)
              : l10n.hpAutoEqStatus(browser.modelCount),
        ),
      ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isIosAudioHost)
            SegmentedSwitch(
              segments: [
                ('AutoEq', l10n.hpSourceBuiltIn),
                ('OPRA', l10n.hpSourceOnline),
              ],
              index: sources.indexOf(browser.source),
              onChanged: (i) => browser.setSource(sources[i]),
            ),
          SizedBox(
            height: 34,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              child: KeyedSubtree(key: ValueKey(key), child: status),
            ),
          ),
        ],
      ),
    );
  }

  static Color _warn(EchoColors c) =>
      c.isDark ? const Color(0xFFE8B45A) : const Color(0xFFA86A10);
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.leading,
    required this.text,
    this.color,
    this.action,
    this.onAction,
  });

  final Widget leading;
  final String text;
  final Color? color;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: color ?? c.fg3),
            ),
          ),
          if (action case final action?)
            Pressable(
              scale: .92,
              onTap: onAction,
              semanticLabel: action,
              child: GlassCard(
                height: 24,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                radius: 10,
                child: Text(
                  action,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchHeader extends SliverPersistentHeaderDelegate {
  _SearchHeader({required this.child});
  final Widget child;

  @override
  double get minExtent => _searchExtent;
  @override
  double get maxExtent => _searchExtent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final c = EchoColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [.8, 1],
          colors: [c.bg, c.bg.withValues(alpha: 0)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: child,
      ),
    );
  }

  @override
  bool shouldRebuild(_SearchHeader old) => old.child != child;
}

/// 常用品牌卡：首字母、名字、型号数；当前耳机所在品牌亮一个点。
class _BrandCard extends StatelessWidget {
  const _BrandCard({
    required this.brand,
    required this.current,
    required this.accent,
    required this.onTap,
  });

  final HeadphoneBrand brand;
  final bool current;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      semanticLabel:
          '${brand.name}，${context.l10n.hpModelCount(brand.productCount)}',
      child: GlassCard(
        width: 112,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        radius: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BrandMonogram(brand.name, size: 30, color: c.surfaceHigh),
                const Spacer(),
                if (current)
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.only(top: 2),
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
            const Spacer(),
            Text(
              brand.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
            Text(
              context.l10n.hpModelCount(brand.productCount),
              style: TextStyle(fontSize: 11.5, color: c.fg3),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    required this.pick,
    required this.current,
    required this.accent,
    required this.onTap,
  });

  final HeadphonePick pick;
  final bool current;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      semanticLabel: '${pick.brand} ${pick.product}，${pick.preset.author}',
      child: GlassCard(
        width: 138,
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 8),
        radius: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${pick.brand} · ${pick.source.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: c.fg3),
                  ),
                ),
                if (current)
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
            Text(
              pick.product,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
            const Spacer(),
            CorrectionSpark(
              values: correctionResponseOf(pick.preset.configuration),
              color: current ? accent : c.fg2,
              width: 114,
              height: 32,
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final bool value, enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Pressable(
            scale: .86,
            onTap: () => Navigator.of(context).maybePop(),
            semanticLabel: context.l10n.back,
            child: SizedBox(
              width: 52,
              height: 48,
              child: Icon(Icons.chevron_left_rounded, size: 28, color: c.fg),
            ),
          ),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
          ),
          Semantics(
            label: title,
            toggled: value,
            child: EchoSwitch(
              value: value,
              onChanged: enabled ? onChanged : null,
              activeColor: settingsAccent(context),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}

class _BypassNotice extends StatelessWidget {
  const _BypassNotice({
    required this.text,
    required this.action,
    required this.onAction,
  });
  final String text, action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      radius: 16,
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: c.fg2)),
          ),
          HpPillButton(label: action, onTap: onAction),
        ],
      ),
    );
  }
}
