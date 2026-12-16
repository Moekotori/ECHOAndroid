import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'eq_curve.dart';
import 'eq_motion.dart';
import '../../design/glass.dart';

/// 主页的预设卡：当前预设一行（点开预设库），下面一排最近用过的快捷切换。
class EqPresetCard extends StatelessWidget {
  const EqPresetCard({
    super.key,
    required this.motion,
    required this.title,
    required this.subtitle,
    required this.recent,
    required this.showSave,
    required this.onOpenLibrary,
    required this.onPick,
    required this.onSave,
  });

  final EqCurveMotion motion;
  final String title, subtitle;

  /// 最近用过的预设：(ID, 显示名)。
  final List<(String, String)> recent;
  final bool showSave;
  final VoidCallback onOpenLibrary;
  final ValueChanged<String> onPick;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final chips = [
      if (showSave)
        _Chip(
          key: const ValueKey('save'),
          label: '+ ${l10n.eqSaveAsPreset}',
          outlined: true,
          onTap: onSave,
        ),
      for (final (id, label) in recent)
        _Chip(key: ValueKey(id), label: label, onTap: () => onPick(id)),
    ];
    return GlassCard(
      radius: 20,
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PressHighlight(
            onTap: onOpenLibrary,
            semanticLabel: '${l10n.preset} $title, ${l10n.eqAllPresets}',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 72,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.surfaceHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: EqThumb.live(motion: motion),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedSwitcher(
                          duration: Motion.of(context, Motion.medium),
                          switchInCurve: Motion.emphasized,
                          transitionBuilder: (child, a) => FadeTransition(
                            opacity: a,
                            child: SlideTransition(
                              position: Tween(
                                begin: const Offset(0, .3),
                                end: Offset.zero,
                              ).animate(a),
                              child: child,
                            ),
                          ),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [...previous, ?current],
                          ),
                          child: Text(
                            title,
                            key: ValueKey(title),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              height: 20 / 15,
                              fontWeight: FontWeight.w600,
                              color: c.fg,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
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
                  const SizedBox(width: 8),
                  Text(
                    l10n.eqAllPresets,
                    style: TextStyle(fontSize: 13, color: c.fg2),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: c.fg2),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: chips.isEmpty
                ? const SizedBox(width: double.infinity)
                : SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      children: [
                        if (recent.isNotEmpty && !showSave) ...[
                          Center(
                            child: Text(
                              l10n.eqRecentLabel,
                              style: TextStyle(fontSize: 12, color: c.fg3),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        for (final (i, chip) in chips.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          _ChipIn(key: chip.key, delay: i, child: chip),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.onTap,
    this.outlined = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: outlined ? null : c.surfaceHigh,
          border: outlined ? Border.all(color: c.hair) : null,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, color: outlined ? c.fg : c.fg2),
        ),
      ),
    );
  }
}

/// 新出现的快捷项从右侧滑入，依次错开 40 毫秒。已在的项保持不动。
class _ChipIn extends StatefulWidget {
  const _ChipIn({super.key, required this.delay, required this.child});
  final int delay;
  final Widget child;

  @override
  State<_ChipIn> createState() => _ChipInState();
}

class _ChipInState extends State<_ChipIn> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final _t = CurvedAnimation(parent: _c, curve: Motion.emphasized);

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration(milliseconds: 40 * widget.delay), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) _c.value = 1;
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _t,
    child: AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Transform.translate(
        offset: Offset(12 * (1 - _t.value), 0),
        child: child,
      ),
      child: widget.child,
    ),
  );
}

/// 预设缩略曲线。[EqThumb.live] 跟随页面的曲线动画实时变形。
class EqThumb extends StatelessWidget {
  const EqThumb({super.key, required this.gains, this.selected = false})
    : motion = null;
  const EqThumb.live({super.key, required EqCurveMotion this.motion})
    : gains = const [],
      selected = true;

  final List<double> gains;
  final EqCurveMotion? motion;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: selected ? c.fg : c.fg3),
      duration: Motion.of(context, Motion.medium),
      curve: Motion.emphasized,
      builder: (context, color, _) => CustomPaint(
        painter: _ThumbPainter(
          motion: motion,
          gains: gains,
          color: color ?? c.fg3,
          base: c.line,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter({
    required this.motion,
    required this.gains,
    required this.color,
    required this.base,
  }) : super(repaint: motion);

  final EqCurveMotion? motion;
  final List<double> gains;
  final Color color, base;

  @override
  void paint(Canvas canvas, Size size) {
    final pad = size.height * .16;
    final rect = Rect.fromLTRB(pad, pad, size.width - pad, size.height - pad);
    canvas.drawLine(
      Offset(rect.left, rect.center.dy),
      Offset(rect.right, rect.center.dy),
      Paint()
        ..color = base
        ..strokeWidth = 1,
    );
    final g = motion?.shown ?? gains;
    final lit = motion?.lit ?? 1;
    canvas.drawPath(
      eqThumbPath(g, rect),
      Paint()
        ..color = motion == null
            ? color
            : Color.lerp(color.withValues(alpha: .45), color, lit)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ThumbPainter old) =>
      motion != null ||
      old.color != color ||
      old.base != base ||
      !identical(old.gains, gains);
}
