import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart' show settingsAccent;
import 'headphone_browser.dart';
import 'headphone_pick.dart';
import 'headphone_preset_sheet.dart';
import 'headphone_rows.dart';
import '../../design/search_field.dart';
import '../../design/page_surface.dart';

/// 推入某品牌的型号页。在里面应用了测量时返回 true。
Future<bool> openHeadphoneBrand(
  BuildContext context, {
  required HeadphoneBrowser browser,
  required HeadphoneCatalogSource source,
  required HeadphoneBrand brand,
}) async =>
    await Navigator.of(context).push(
      CupertinoPageRoute<bool>(
        builder: (_) =>
            HeadphoneBrandPage(browser: browser, source: source, brand: brand),
      ),
    ) ??
    false;

/// 一个品牌下的全部型号：按类别分组，型号多时可以就地筛选。
class HeadphoneBrandPage extends StatefulWidget {
  const HeadphoneBrandPage({
    super.key,
    required this.browser,
    required this.source,
    required this.brand,
  });

  final HeadphoneBrowser browser;
  final HeadphoneCatalogSource source;
  final HeadphoneBrand brand;

  @override
  State<HeadphoneBrandPage> createState() => _HeadphoneBrandPageState();
}

class _HeadphoneBrandPageState extends State<HeadphoneBrandPage> {
  late Future<List<HeadphoneProduct>> _products = _load();
  final _filter = TextEditingController();
  HeadphoneKind? _kind;

  Future<List<HeadphoneProduct>> _load() =>
      widget.browser.products(widget.source, widget.brand.id);

  void _retry() {
    final products = _load()..ignore();
    setState(() {
      _products = products;
    });
  }

  @override
  void initState() {
    super.initState();
    _filter.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _open(HeadphoneProduct product) async {
    final applied = await showHeadphonePresetSheet(context, product: product);
    if (applied && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return PageSurface(
      child: Column(
        children: [
          SizedBox(height: pad.top),
          _BackBar(title: widget.brand.name),
          Expanded(
            child: FutureBuilder<List<HeadphoneProduct>>(
              future: _products,
              builder: (context, snap) => AnimatedSwitcher(
                duration: Motion.of(context, Motion.medium),
                child: switch (snap) {
                  AsyncSnapshot(:final data?) => _list(context, data),
                  AsyncSnapshot(
                    connectionState: ConnectionState.done,
                    hasError: true,
                  ) =>
                    HpMessage(
                      key: const ValueKey('error'),
                      title: context.l10n.hpLoadFailed,
                      action: context.l10n.hpRetry,
                      onAction: _retry,
                    ),
                  _ => const Align(
                    key: ValueKey('loading'),
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: 92),
                      child: SkeletonRows(count: 7, monogram: false),
                    ),
                  ),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, List<HeadphoneProduct> all) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final accent = settingsAccent(context);
    final pad = MediaQuery.paddingOf(context);
    final currentId = s.text('headphonePresetId');
    final kinds = {for (final p in all) ?headphoneKind(p.subtype)};
    final raw = _filter.text.trim().toLowerCase();
    final q = foldHeadphoneName(raw);
    bool matches(HeadphoneProduct p) => q.isEmpty
        ? p.name.toLowerCase().contains(raw)
        : foldHeadphoneName(p.name).contains(q);
    final shown = [
      for (final p in all)
        if ((_kind == null || headphoneKind(p.subtype) == _kind) &&
            (raw.isEmpty || matches(p)))
          p,
    ];
    final groups = <HeadphoneKind?, List<HeadphoneProduct>>{};
    for (final k in [...HeadphoneKind.values, null]) {
      final items = [
        for (final p in shown)
          if (headphoneKind(p.subtype) == k) p,
      ];
      if (items.isNotEmpty) groups[k] = items;
    }
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 2),
        child: Text(
          widget.brand.name,
          style: TextStyle(
            fontSize: 30,
            height: 38 / 30,
            fontWeight: FontWeight.w700,
            letterSpacing: -.5,
            color: c.fg,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: Text(
          '${l10n.hpModelCount(all.length)} · ${widget.source.label}',
          style: TextStyle(fontSize: 13, color: c.fg3),
        ),
      ),
      if (all.length > 12)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
          child: EchoSearchField(
            controller: _filter,
            hint: l10n.hpFilterBrand(widget.brand.name),
          ),
        ),
      if (kinds.length > 1)
        _KindChips(
          kinds: kinds,
          selected: _kind,
          onSelect: (k) => setState(() => _kind = k),
        ),
    ];
    if (all.isEmpty) {
      children.add(HpMessage(title: l10n.hpBrandEmpty));
    } else if (shown.isEmpty) {
      final hidden = _kind != null && all.any(matches);
      children.add(
        HpMessage(
          title: hidden
              ? l10n.hpMatchesOtherKind(_filter.text.trim())
              : l10n.hpNoResults(_filter.text.trim()),
          action: hidden ? l10n.hpAllKinds : l10n.clearSearch,
          onAction: hidden ? () => setState(() => _kind = null) : _filter.clear,
        ),
      );
    }
    for (final MapEntry(key: kind, value: items) in groups.entries) {
      if (groups.length > 1 || (kind != null && kinds.length > 1)) {
        children.add(
          HpSectionLabel(
            kind == null
                ? l10n.hpModelsSection
                : headphoneKindLabel(l10n, kind),
          ),
        );
      }
      for (final p in items) {
        children.add(
          ProductRow(
            product: p,
            currentPresetId: currentId,
            accent: accent,
            query: _filter.text,
            onTap: () => _open(p),
          ),
        );
      }
    }
    return ListView(
      key: const ValueKey('list'),
      padding: EdgeInsets.only(bottom: pad.bottom + 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      children: [
        for (final (i, w) in children.indexed)
          i < 12 ? StaggerIn(order: i, child: w) : w,
      ],
    );
  }
}

/// 型号的类别筛选：全部 / 头戴 / 入耳 / 平头。
class _KindChips extends StatelessWidget {
  const _KindChips({
    required this.kinds,
    required this.selected,
    required this.onSelect,
  });

  final Set<HeadphoneKind> kinds;
  final HeadphoneKind? selected;
  final ValueChanged<HeadphoneKind?> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        children: [
          HpChip(
            label: l10n.hpSubAll,
            on: selected == null,
            onTap: () => onSelect(null),
          ),
          for (final k in HeadphoneKind.values)
            if (kinds.contains(k))
              HpChip(
                label: headphoneKindLabel(l10n, k),
                on: selected == k,
                onTap: () => onSelect(k),
              ),
        ],
      ),
    );
  }
}

/// 可选中的小胶囊。
class HpChip extends StatelessWidget {
  const HpChip({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final d = Motion.of(context, Motion.medium);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Pressable(
        scale: .94,
        onTap: onTap,
        semanticLabel: label,
        child: AnimatedContainer(
          duration: d,
          curve: Motion.emphasized,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? c.fg : c.surface,
            borderRadius: BorderRadius.circular(99),
          ),
          // 宽度只按文字收紧，放进 Wrap 时不会撑满一行。
          child: Center(
            widthFactor: 1,
            child: AnimatedDefaultTextStyle(
              duration: d,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: on ? c.bg : c.fg2,
              ),
              child: Text.rich(
                TextSpan(
                  text: label,
                  children: [
                    if (count case final n?)
                      TextSpan(
                        text: '  $n',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackBar extends StatelessWidget {
  const _BackBar({required this.title});
  final String title;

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
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
          ),
          const SizedBox(width: 52),
        ],
      ),
    );
  }
}
