import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart';
import '../settings/settings_controller.dart';
import 'eq_curve.dart';
import 'eq_motion.dart';

/// 预设库：约六成屏高，标签以下的列表单独滚动。点一项立即生效，可以边听边挑。
Future<void> showEqPresetLibrary(
  BuildContext context, {
  required EqCurveMotion motion,
}) => showEchoSheet<void>(
  context,
  builder: (_) => _PresetLibrary(motion: motion),
);

/// 给当前曲线起名并保存。
Future<void> showEqSavePreset(BuildContext context) async {
  final s = SettingsScope.read(context);
  final name = await showEchoSheet<String>(
    context,
    builder: (_) => const _SaveSheet(),
  );
  if (name == null || name.trim().isEmpty) return;
  saveEqUserPreset(s, name);
}

class _PresetLibrary extends StatefulWidget {
  const _PresetLibrary({required this.motion});
  final EqCurveMotion motion;

  @override
  State<_PresetLibrary> createState() => _PresetLibraryState();
}

class _PresetLibraryState extends State<_PresetLibrary> {
  static const _cats = <EqCategory?>[null, ...EqCategory.values];
  final _pages = PageController();
  String _query = '';
  String? _editing;
  final _tabKeys = [for (final _ in _cats) GlobalKey()];
  final _tabsBox = GlobalKey();
  final _selectedKey = GlobalKey();
  List<Rect> _tabRects = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measure();
      _revealSelected();
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// 量出每个标签的位置，指示条在它们之间跟手插值。
  void _measure() {
    final box = _tabsBox.currentContext?.findRenderObject();
    if (box is! RenderBox || !mounted) return;
    final rects = <Rect>[];
    for (final key in _tabKeys) {
      final tab = key.currentContext?.findRenderObject();
      if (tab is! RenderBox) return;
      rects.add(tab.localToGlobal(Offset.zero, ancestor: box) & tab.size);
    }
    setState(() => _tabRects = rects);
  }

  /// 打开时把当前预设滚到列表视野里。
  void _revealSelected() {
    final ctx = _selectedKey.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: .3,
      duration: Motion.of(context, const Duration(milliseconds: 520)),
      curve: Motion.emphasized,
    );
  }

  double get _page => _pages.hasClients && _pages.position.haveDimensions
      ? _pages.page ?? 0
      : _pages.initialPage.toDouble();

  void _pickTab(int i) {
    if (!_pages.hasClients || _pages.page?.round() == i) return;
    final d = Motion.of(context, const Duration(milliseconds: 420));
    if (d == Duration.zero) {
      _pages.jumpToPage(i);
    } else {
      _pages.animateToPage(i, duration: d, curve: Motion.emphasized);
    }
  }

  void _pick(SettingsController s, String id) {
    if (_editing != null) {
      setState(() => _editing = null);
      return;
    }
    if (s.text('eqPreset') == id) return;
    HapticFeedback.selectionClick();
    applyEqPreset(s, id);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final mq = MediaQuery.of(context);
    final height = (mq.size.height * .62).clamp(
      320.0,
      mq.size.height - mq.viewInsets.bottom - mq.padding.top - 24,
    );
    final current = s.text('eqPreset');
    final searching = _query.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        height: height + mq.padding.bottom,
        padding: EdgeInsets.only(bottom: mq.padding.bottom),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.isDark ? const Color(0xFF1D1D23) : const Color(0xFFFFFFFF),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x4D000000),
              blurRadius: 40,
              offset: Offset(0, -8),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 36,
                height: 5,
                decoration: BoxDecoration(
                  color: c.hair,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.eqInUse,
                          style: TextStyle(fontSize: 12, color: c.fg3),
                        ),
                        SizedBox(
                          height: 28,
                          child: AnimatedSwitcher(
                            duration: Motion.of(context, Motion.medium),
                            switchInCurve: Motion.emphasized,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, a) => FadeTransition(
                              opacity: a,
                              child: SlideTransition(
                                position: Tween(
                                  begin: const Offset(0, .35),
                                  end: Offset.zero,
                                ).animate(a),
                                child: child,
                              ),
                            ),
                            layoutBuilder: (cur, prev) => Stack(
                              alignment: Alignment.centerLeft,
                              children: [...prev, ?cur],
                            ),
                            child: Text(
                              equalizerPresetLabel(l10n, current),
                              key: ValueKey(current),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 20,
                                height: 28 / 20,
                                fontWeight: FontWeight.w600,
                                color: c.fg,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Pressable(
                    scale: .92,
                    onTap: () => Navigator.of(context).pop(),
                    semanticLabel: l10n.done,
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.fg,
                        borderRadius: BorderRadius.circular(17),
                      ),
                      child: Text(
                        l10n.done,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.bg,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 60,
              child: RepaintBoundary(
                child: CustomPaint(painter: _WidePainter(widget.motion, c)),
              ),
            ),
            _SearchField(
              hint: l10n.eqSearchPresets,
              onChanged: (v) => setState(() {
                _query = v;
                _editing = null;
              }),
            ),
            // 搜索时收起分类，结果跨全部分类。
            AnimatedSize(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.emphasized,
              child: AnimatedOpacity(
                opacity: searching ? 0 : 1,
                duration: Motion.of(context, Motion.fast),
                child: searching
                    ? const SizedBox(width: double.infinity, height: 8)
                    : _tabs(c, l10n),
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, const Duration(milliseconds: 320)),
                switchInCurve: Motion.emphasized,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0, .03),
                      end: Offset.zero,
                    ).animate(a),
                    child: child,
                  ),
                ),
                child: searching
                    ? KeyedSubtree(
                        key: const ValueKey('search'),
                        child: _list(s, c, l10n, current, null, _query),
                      )
                    : PageView(
                        key: const PageStorageKey('eqPresetPages'),
                        controller: _pages,
                        onPageChanged: (_) {
                          HapticFeedback.selectionClick();
                          if (_editing != null) setState(() => _editing = null);
                        },
                        children: [
                          for (final cat in _cats)
                            _list(s, c, l10n, current, cat, ''),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabs(EchoColors c, AppLocalizations l10n) => Container(
    margin: const EdgeInsets.only(top: 10),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: c.line)),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: AnimatedBuilder(
        animation: _pages,
        builder: (context, _) {
          final page = _page;
          return Stack(
            key: _tabsBox,
            clipBehavior: Clip.none,
            children: [
              Row(
                children: [
                  for (final (i, cat) in _cats.indexed) ...[
                    if (i > 0) const SizedBox(width: 22),
                    GestureDetector(
                      key: _tabKeys[i],
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _pickTab(i),
                      child: Semantics(
                        selected: page.round() == i,
                        button: true,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 11),
                          child: Text(
                            cat == null
                                ? l10n.eqCategoryAll
                                : equalizerCategoryLabel(l10n, cat),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              // 颜色随翻页进度渐变，不跳。
                              color: Color.lerp(
                                c.fg3,
                                c.fg,
                                (1 - (page - i).abs()).clamp(0.0, 1.0),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (_indicatorRect(page) case final r?)
                Positioned(
                  left: r.left,
                  width: r.width,
                  bottom: 0,
                  height: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.fg,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );

  /// 指示条跟着翻页进度走：前沿先到、后沿后跟，中途略微拉长，像被拖过去。
  Rect? _indicatorRect(double page) {
    if (_tabRects.length != _cats.length) return null;
    final p = page.clamp(0.0, _cats.length - 1.0);
    final i0 = p.floor(), i1 = p.ceil();
    final f = p - i0;
    final a = _tabRects[i0], b = _tabRects[i1];
    final lead = Curves.easeOutCubic.transform(f);
    final trail = Curves.easeInCubic.transform(f);
    final left = a.left + (b.left - a.left) * trail;
    final right = a.right + (b.right - a.right) * lead;
    return Rect.fromLTRB(left, 0, right, 2);
  }

  Widget _list(
    SettingsController s,
    EchoColors c,
    AppLocalizations l10n,
    String current,
    EqCategory? only,
    String query,
  ) {
    final kw = query.trim().toLowerCase();
    final all = eqLibrary(s);
    final rows = <Widget>[];
    final cats = only == null ? EqCategory.values : [only];
    for (final cat in cats) {
      final items = [
        for (final p in all)
          if (p.category == cat &&
              (kw.isEmpty ||
                  '${equalizerPresetLabel(l10n, p.id)} ${equalizerPresetDetail(l10n, p.id)}'
                      .toLowerCase()
                      .contains(kw)))
            p,
      ];
      final mine = cat == EqCategory.mine && kw.isEmpty;
      if (items.isEmpty && !mine) continue;
      if (only == null || cat == EqCategory.target || mine) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    only == null ? equalizerCategoryLabel(l10n, cat) : '',
                    style: TextStyle(fontSize: 12, color: c.fg3),
                  ),
                ),
                if (cat == EqCategory.target)
                  Text(
                    l10n.eqTargetApprox,
                    style: TextStyle(fontSize: 12, color: c.fg3),
                  ),
                if (mine && items.any((p) => p.isUser))
                  Text(
                    l10n.eqLongPressDelete,
                    style: TextStyle(fontSize: 12, color: c.fg3),
                  ),
              ],
            ),
          ),
        );
      }
      for (final p in items) {
        final item = _PresetItem(
          key: ValueKey(p.id),
          preset: p,
          selected: p.id == current,
          editing: _editing == p.id,
          onTap: () => _pick(s, p.id),
          onLongPress: p.isUser
              ? () {
                  HapticFeedback.mediumImpact();
                  setState(() => _editing = p.id);
                }
              : null,
          onDelete: () {
            setState(() => _editing = null);
            deleteEqUserPreset(s, p.id);
            showEchoToast(context, l10n.eqPresetDeleted);
          },
        );
        // 「全部」页里的当前项用于打开时自动滚到视野内。
        rows.add(
          only == null && kw.isEmpty && p.id == current
              ? KeyedSubtree(key: _selectedKey, child: item)
              : item,
        );
      }
      if (mine) {
        rows.add(
          PressHighlight(
            onTap: () => showEqSavePreset(context),
            semanticLabel: l10n.eqSaveCurrent,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(color: c.hair),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(Icons.add_rounded, size: 18, color: c.fg3),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    l10n.eqSaveCurrent,
                    style: TextStyle(fontSize: 15, color: c.fg2),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: EchoEmptyState(
          dense: true,
          title: l10n.eqNoMatch,
          detail: kw.isEmpty ? null : l10n.searchNoResultsDetail,
        ),
      );
    }
    return ListView(
      key: PageStorageKey(
        'eqPresetList${only?.name ?? 'all'}${kw.isEmpty ? '' : '?'}',
      ),
      padding: const EdgeInsets.only(bottom: 28),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      children: rows,
    );
  }
}

class _PresetItem extends StatelessWidget {
  const _PresetItem({
    super.key,
    required this.preset,
    required this.selected,
    required this.editing,
    required this.onTap,
    required this.onDelete,
    this.onLongPress,
  });

  final EqPreset preset;
  final bool selected, editing;
  final VoidCallback onTap, onDelete;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final d = Motion.of(context, Motion.medium);
    final name = equalizerPresetLabel(l10n, preset.id);
    return GestureDetector(
      onLongPress: onLongPress,
      child: PressHighlight(
        onTap: onTap,
        semanticLabel: name,
        child: Semantics(
          selected: selected,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: d,
                  curve: Motion.emphasized,
                  width: 56,
                  height: 34,
                  decoration: BoxDecoration(
                    color: selected
                        ? (c.isDark ? c.bg : c.surfaceHigh)
                        : c.surface,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: _StaticThumb(gains: preset.gains, selected: selected),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                height: 20 / 15,
                                color: c.fg,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          if (preset.target) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(color: c.hair),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                l10n.eqTargetTag,
                                style: TextStyle(
                                  fontSize: 10,
                                  height: 15 / 10,
                                  color: c.fg3,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        equalizerPresetDetail(l10n, preset.id),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 16 / 12,
                          color: c.fg3,
                        ),
                      ),
                    ],
                  ),
                ),
                AnimatedSwitcher(
                  duration: d,
                  switchInCurve: Motion.springOf(context),
                  transitionBuilder: (child, a) =>
                      ScaleTransition(scale: a, child: child),
                  child: editing
                      ? Pressable(
                          key: const ValueKey('del'),
                          scale: .92,
                          onTap: onDelete,
                          semanticLabel: l10n.eqDeletePreset,
                          child: Container(
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: c.isDark
                                  ? const Color(0xFFFF6A6A)
                                  : const Color(0xFFE03B3B),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Text(
                              l10n.eqDeletePreset,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        )
                      : AnimatedScale(
                          key: const ValueKey('check'),
                          scale: selected ? 1 : .4,
                          duration: Motion.of(
                            context,
                            const Duration(milliseconds: 460),
                          ),
                          curve: Motion.springOf(context),
                          child: AnimatedOpacity(
                            opacity: selected ? 1 : 0,
                            duration: Motion.of(context, Motion.fast),
                            child: Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: c.fg,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StaticThumb extends StatelessWidget {
  const _StaticThumb({required this.gains, required this.selected});
  final List<double> gains;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: selected ? c.fg : c.fg3),
      duration: Motion.of(context, Motion.medium),
      builder: (context, color, _) =>
          CustomPaint(painter: _StaticThumbPainter(gains, color ?? c.fg3)),
    );
  }
}

class _StaticThumbPainter extends CustomPainter {
  _StaticThumbPainter(this.gains, this.color);
  final List<double> gains;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTRB(5, 5, size.width - 5, size.height - 5);
    canvas.drawPath(
      eqThumbPath(gains, rect),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_StaticThumbPainter old) =>
      old.color != color || !identical(old.gains, gains);
}

/// 预设库顶部的宽曲线，和主图同一份弹簧状态，切预设时一起形变。
class _WidePainter extends CustomPainter {
  _WidePainter(this.m, this.c) : super(repaint: m);
  final EqCurveMotion m;
  final EchoColors c;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTRB(22, 8, size.width - 22, size.height - 8);
    final zero = rect.center.dy;
    canvas.drawLine(
      Offset(rect.left, zero),
      Offset(rect.right, zero),
      Paint()
        ..color = c.hair
        ..strokeWidth = 1,
    );
    final curve = eqThumbPath(m.shown, rect);
    final ink = Color.lerp(c.fg3, c.fg, m.lit)!;
    canvas.drawPath(
      Path.from(curve)
        ..lineTo(rect.right, zero)
        ..lineTo(rect.left, zero)
        ..close(),
      Paint()..color = ink.withValues(alpha: .07),
    );
    canvas.drawPath(
      curve,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_WidePainter old) => old.m != m || old.c != c;
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.hint, required this.onChanged});
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      height: 38,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: c.isDark ? c.surfaceHigh : c.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 18, color: c.fg3),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              cursorColor: c.fg,
              style: TextStyle(fontSize: 14, color: c.fg),
              decoration: InputDecoration.collapsed(
                hintText: hint,
                hintStyle: TextStyle(fontSize: 14, color: c.fg3),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveSheet extends StatefulWidget {
  const _SaveSheet();

  @override
  State<_SaveSheet> createState() => _SaveSheetState();
}

class _SaveSheetState extends State<_SaveSheet> {
  late final _name = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name.text.isEmpty) {
      _name.text = context.l10n.eqDefaultPresetName;
      _name.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _name.text.length,
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    void submit() => Navigator.of(context).pop(_name.text);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetFrame(
        title: l10n.eqSaveAsPreset,
        children: [
          Container(
            height: 46,
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: c.isDark ? c.surfaceHigh : c.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              controller: _name,
              autofocus: true,
              maxLength: 24,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => submit(),
              cursorColor: c.fg,
              style: TextStyle(fontSize: 15, color: c.fg),
              decoration: InputDecoration.collapsed(
                hintText: l10n.eqPresetName,
                hintStyle: TextStyle(color: c.fg3),
              ).copyWith(counterText: ''),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SheetButton(
                  label: l10n.cancel,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                SheetButton(label: l10n.save, primary: true, onTap: submit),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
