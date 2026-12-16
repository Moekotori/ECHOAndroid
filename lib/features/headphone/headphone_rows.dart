import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/colors.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'correction_graph.dart';
import 'correction_response.dart';
import 'headphone_pick.dart';

/// 品牌行的固定高度，字母索引据此算跳转位置。
const brandRowExtent = 60.0;

/// 字母分组标题的固定高度。
const letterRowExtent = 34.0;

/// 区块小标题，例如「品牌」「最近使用」。
class HpSectionLabel extends StatelessWidget {
  const HpSectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 20, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: c.fg2)),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 品牌首字母方块。
class BrandMonogram extends StatelessWidget {
  const BrandMonogram(this.name, {super.key, this.size = 38, this.color});
  final String name;
  final double size;

  /// 底色；默认用 surface，放在 surface 卡片上时换一档。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ch = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        borderRadius: BorderRadius.circular(size * .32),
      ),
      child: Text(
        ch,
        style: TextStyle(
          fontSize: size * .4,
          fontWeight: FontWeight.w700,
          color: c.fg2,
        ),
      ),
    );
  }
}

/// 品牌行：首字母、名字、型号数；当前耳机所在品牌亮一个点。
class BrandRow extends StatelessWidget {
  const BrandRow({
    super.key,
    required this.brand,
    required this.current,
    required this.accent,
    required this.onTap,
    this.query = '',
  });

  final HeadphoneBrand brand;
  final bool current;
  final Color accent;
  final VoidCallback onTap;
  final String query;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel:
          '${brand.name}，${context.l10n.hpModelCount(brand.productCount)}',
      child: SizedBox(
        height: brandRowExtent,
        child: Padding(
          // 右侧多留一点，给字母索引让位。
          padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 34, 0),
          child: Row(
            children: [
              BrandMonogram(brand.name),
              const SizedBox(width: 14),
              Expanded(
                child: HighlightText(
                  brand.name,
                  query: query,
                  accent: accent,
                  style: TextStyle(fontSize: 16, color: c.fg),
                ),
              ),
              if (current)
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
              Text(
                '${brand.productCount}',
                style: TextStyle(
                  fontSize: 13,
                  color: c.fg3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: c.fg3),
            ],
          ),
        ),
      ),
    );
  }
}

/// 型号行：名字、类别与测量来源，右侧是第一份（或正在用的那份）测量的缩略曲线。
class ProductRow extends StatelessWidget {
  const ProductRow({
    super.key,
    required this.product,
    required this.currentPresetId,
    required this.accent,
    required this.onTap,
    this.showBrand = false,
    this.query = '',
  });

  final HeadphoneProduct product;
  final String currentPresetId;
  final Color accent;
  final VoidCallback onTap;
  final bool showBrand;
  final String query;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final using = product.presets
        .where((p) => p.id == currentPresetId)
        .firstOrNull;
    final shown = using ?? product.presets.first;
    final kind = headphoneKind(product.subtype);
    final meta = [
      if (showBrand && kind != null) headphoneKindLabel(l10n, kind),
      shown.author,
      if (product.presets.length > 1)
        l10n.hpMoreMeasurements(product.presets.length - 1),
    ].join(' · ');
    final nameStyle = TextStyle(fontSize: 16, color: c.fg);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: '${product.brand} ${product.name}，$meta',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 11, 20, 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: showBrand
                            ? HighlightText(
                                '${product.brand} ${product.name}',
                                query: query,
                                accent: accent,
                                style: nameStyle,
                                dimPrefix: product.brand.length,
                              )
                            : HighlightText(
                                product.name,
                                query: query,
                                accent: accent,
                                style: nameStyle,
                              ),
                      ),
                      if (using != null) ...[
                        const SizedBox(width: 8),
                        InUseBadge(accent: accent),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: c.fg3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            CorrectionSpark(
              values: correctionResponseOf(shown.configuration),
              color: using != null ? accent : c.fg2,
            ),
          ],
        ),
      ),
    );
  }
}

/// 「使用中」小标签。
class InUseBadge extends StatelessWidget {
  const InUseBadge({super.key, required this.accent});
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        context.l10n.hpInUseBadge,
        style: TextStyle(
          fontSize: 10.5,
          height: 14 / 10.5,
          fontWeight: FontWeight.w700,
          color: c.bg,
        ),
      ),
    );
  }
}

/// 来源小标签：AutoEq / OPRA。
class SourceBadge extends StatelessWidget {
  const SourceBadge(this.source, {super.key});
  final HeadphoneCatalogSource source;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.surfaceHigh,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        source.label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: c.fg,
        ),
      ),
    );
  }
}

/// 把关键词在文字里标出来：加粗并画一道强调色下划线。
/// [dimPrefix] 让前面若干字符（例如品牌名）用次要颜色。
class HighlightText extends StatelessWidget {
  const HighlightText(
    this.text, {
    super.key,
    required this.query,
    required this.accent,
    required this.style,
    this.dimPrefix = 0,
  });

  final String text, query;
  final Color accent;
  final TextStyle style;
  final int dimPrefix;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final q = query.trim().toLowerCase();
    final at = q.isEmpty ? -1 : text.toLowerCase().indexOf(q);
    final marks = List<bool>.generate(
      text.length,
      (i) => at >= 0 && i >= at && i < at + q.length,
    );
    final spans = <TextSpan>[];
    var start = 0;
    (bool, bool) kind(int i) => (i < dimPrefix, marks[i]);
    for (var i = 1; i <= text.length; i++) {
      if (i < text.length && kind(i) == kind(start)) continue;
      final (dim, mark) = kind(start);
      spans.add(
        TextSpan(
          text: text.substring(start, i),
          style: TextStyle(
            color: dim && !mark ? c.fg2 : null,
            fontWeight: mark ? FontWeight.w700 : null,
            decoration: mark ? TextDecoration.underline : null,
            decorationColor: accent,
            decorationThickness: 2,
          ),
        ),
      );
      start = i;
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 读取中的占位行，微微闪烁。
class SkeletonRows extends StatefulWidget {
  const SkeletonRows({super.key, this.count = 6, this.monogram = true});
  final int count;
  final bool monogram;

  @override
  State<SkeletonRows> createState() => _SkeletonRowsState();
}

class _SkeletonRowsState extends State<SkeletonRows>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final fill = Color.lerp(
          c.surface,
          c.surfaceHigh,
          Curves.easeInOut.transform(_c.value),
        )!;
        Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(h / 2.5),
          ),
        );
        return Column(
          children: [
            for (var i = 0; i < widget.count; i++)
              SizedBox(
                height: brandRowExtent,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      if (widget.monogram) ...[
                        bar(38, 38),
                        const SizedBox(width: 14),
                      ],
                      bar(90.0 + (i * 37) % 80, 14),
                      const Spacer(),
                      bar(widget.monogram ? 22 : 72, widget.monogram ? 12 : 24),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 加载失败或空结果的说明块，可带一个按钮。
class HpMessage extends StatelessWidget {
  const HpMessage({
    super.key,
    required this.title,
    this.detail,
    this.action,
    this.onAction,
  });

  final String title;
  final String? detail, action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => EchoEmptyState(
    title: title,
    detail: detail,
    action: action,
    onAction: onAction,
  );
}

/// 浅底圆角小按钮。
class HpPillButton extends StatelessWidget {
  const HpPillButton({super.key, required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surfaceHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: c.fg,
          ),
        ),
      ),
    );
  }
}
