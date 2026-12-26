import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import 'correction_graph.dart';
import 'correction_motion.dart';
import 'headphone_pick.dart';
import 'headphone_rows.dart';
import '../../design/glass.dart';

/// 当前耳机卡上要显示的内容。旧版内置预设只有型号名，没有曲线。
typedef HeroInfo = ({
  String title,
  String? eyebrow,
  String? byline,
  HeadphoneCatalogSource? source,
});

/// 页面顶部的当前耳机卡：型号、测量来源、校正曲线，以及前级和「按住对比」。
class HeadphoneHero extends StatelessWidget {
  const HeadphoneHero({
    super.key,
    required this.info,
    required this.motion,
    required this.accent,
    required this.active,
    required this.holding,
    required this.haptics,
    required this.strength,
    required this.preampDb,
    required this.filterCount,
    required this.onStrengthChanged,
    required this.onHold,
    this.onAudition,
  });

  /// 还没选耳机时为 null。
  final HeroInfo? info;
  final CorrectionMotion motion;
  final Color accent;

  /// 校正开着且没被旁路。
  final bool active;
  final bool holding, haptics;
  final double? strength, preampDb;
  final int? filterCount;
  final ValueChanged<double> onStrengthChanged;
  final ValueChanged<bool> onHold;
  final VoidCallback? onAudition;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final info = this.info;
    final legacy = info != null && preampDb == null;
    final caption = info == null
        ? null
        : !active
        ? l10n.hpOffCaption
        : legacy
        ? l10n.hpLegacyCurve
        : null;
    return GlassCard(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      radius: 26,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.medium),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Motion.exit,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topLeft,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, .12),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
            child: info == null
                ? const _EmptyTitle(key: ValueKey('empty'))
                : _Title(key: ValueKey(info), info: info, dim: !active),
          ),
          const SizedBox(height: 10),
          Stack(
            children: [
              AnimatedOpacity(
                opacity: info == null ? .5 : 1,
                duration: Motion.of(context, Motion.medium),
                child: CorrectionGraph(
                  motion: motion,
                  accent: accent,
                  haptics: haptics,
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                top: 52,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: caption == null ? 0 : 1,
                    duration: Motion.of(context, Motion.medium),
                    child: Text(
                      caption ?? '',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: c.fg2),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (strength case final value? when info != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(l10n.hpStrength, style: TextStyle(color: c.fg2)),
                  Text(
                    l10n.hpStrengthPercent(value.round()),
                    style: TextStyle(
                      color: c.fg,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            Semantics(
              label: l10n.hpStrength,
              child: SliderTheme(
                data: SliderTheme.of(
                  context,
                ).copyWith(tickMarkShape: SliderTickMarkShape.noTickMark),
                child: Slider(
                  value: value,
                  max: 100,
                  divisions: 100,
                  activeColor: accent,
                  onChanged: onStrengthChanged,
                  semanticFormatterCallback: (value) =>
                      l10n.hpStrengthPercent(value.round()),
                ),
              ),
            ),
          ] else if (preampDb != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.hpFixedStrength,
                style: TextStyle(fontSize: 12, color: c.fg2),
              ),
            ),
          if (info != null && preampDb != null && filterCount != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: AnimatedOpacity(
                opacity: active ? 1 : .45,
                duration: Motion.of(context, Motion.medium),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          _Chip(
                            text: l10n.hpPreamp(formatDb(preampDb!)),
                            strong: formatDb(preampDb!),
                          ),
                          _Chip(
                            text: l10n.hpFilterCount(filterCount!),
                            strong: '$filterCount',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (onAudition case final audition?)
                      Opacity(
                        opacity: strength == 0 ? .45 : 1,
                        child: HpPillButton(
                          label: l10n.soundAudition,
                          onTap: active && strength != 0 ? audition : null,
                        ),
                      )
                    else
                      _HoldButton(
                        enabled: active && strength != 0,
                        holding: holding,
                        accent: accent,
                        haptics: haptics,
                        onHold: onHold,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({super.key, required this.info, required this.dim});
  final HeroInfo info;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedOpacity(
      opacity: dim ? .5 : 1,
      duration: Motion.of(context, Motion.medium),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (info.eyebrow case final eyebrow?)
                  Text(
                    eyebrow,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.fg2),
                  ),
                Text(
                  info.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 23,
                    height: 30 / 23,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.3,
                    color: c.fg,
                  ),
                ),
                if (info.byline case final byline?)
                  Text(
                    byline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.fg2),
                  ),
              ],
            ),
          ),
          if (info.source case final source?) ...[
            const SizedBox(width: 12),
            SourceBadge(source),
          ],
        ],
      ),
    );
  }
}

class _EmptyTitle extends StatelessWidget {
  const _EmptyTitle({super.key});

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(Icons.headphones_rounded, size: 22, color: c.fg2),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.hpEmptyTitle,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: c.fg,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                l10n.hpEmptyDetail,
                style: TextStyle(fontSize: 13, height: 1.4, color: c.fg2),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.strong});

  /// 整句文字，其中 [strong] 那一段加粗。
  final String text, strong;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text.rich(
        TextSpan(
          style: TextStyle(color: c.fg2),
          children: switch (text.indexOf(strong)) {
            -1 => [TextSpan(text: text)],
            final at => [
              TextSpan(text: text.substring(0, at)),
              TextSpan(
                text: strong,
                style: TextStyle(color: c.fg, fontWeight: FontWeight.w600),
              ),
              TextSpan(text: text.substring(at + strong.length)),
            ],
          },
        ),
        style: const TextStyle(
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 按住期间临时旁路校正，松手恢复；和均衡器页的「按住对比」一样。
class _HoldButton extends StatelessWidget {
  const _HoldButton({
    required this.enabled,
    required this.holding,
    required this.accent,
    required this.haptics,
    required this.onHold,
  });

  final bool enabled, holding, haptics;
  final Color accent;
  final ValueChanged<bool> onHold;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    void release(_) {
      if (holding) onHold(false);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: l10n.hpHoldCompare,
      child: Listener(
        onPointerDown: enabled
            ? (_) {
                if (haptics) EchoHaptics.lightImpact(context);
                onHold(true);
              }
            : null,
        onPointerUp: release,
        onPointerCancel: release,
        child: AnimatedScale(
          scale: holding ? .95 : 1,
          duration: Motion.of(context, Motion.fast),
          curve: Motion.springOf(context),
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.fast),
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: holding ? accent : c.surfaceHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              holding ? l10n.hpHolding : l10n.hpHoldCompare,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: holding ? c.bg : c.fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
