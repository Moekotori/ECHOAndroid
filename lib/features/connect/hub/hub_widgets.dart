import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/press_highlight.dart';
import '../../../design/pressable.dart';
import '../../../design/glass.dart';

/// 互联页共用的分区、卡片、行和小标签。

const hubOnline = Color(0xFF34C759);
const hubWarn = Color(0xFFFF9F0A);

class HubSection extends StatelessWidget {
  const HubSection({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.footer,
    this.top = 28,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final String? footer;
  final double top;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, top, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.3,
                      color: c.fg,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          child,
          if (footer case final text?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                text,
                style: TextStyle(fontSize: 12, height: 18 / 12, color: c.fg3),
              ),
            ),
        ],
      ),
    );
  }
}

/// 圆角卡片，子项之间自动加细分隔线（从图标右侧起）。
class HubCard extends StatelessWidget {
  const HubCard({super.key, required this.children, this.inset = 64});
  final List<Widget> children;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return GlassCard(
      radius: 20,
      clip: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Padding(
                padding: EdgeInsets.only(left: inset),
                child: Container(height: .5, color: c.hair),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class HubRow extends StatelessWidget {
  const HubRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.subtitleColor,
    this.trailing,
    this.onTap,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            SizedBox.square(dimension: 38, child: Center(child: leading)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: c.fg,
                    ),
                  ),
                  if (subtitle case final s?) ...[
                    const SizedBox(height: 2),
                    Text(
                      s,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: subtitleColor ?? c.fg2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing case final t?) ...[const SizedBox(width: 10), t],
          ],
        ),
      ),
    );
  }
}

/// 灰底圆角图标格，用作行首图标。
class HubIconTile extends StatelessWidget {
  const HubIconTile({
    super.key,
    required this.icon,
    this.color,
    this.size = 38,
  });
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.fg.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(size * .3),
      ),
      child: Icon(icon, size: size * .55, color: color ?? c.fg),
    );
  }
}

/// 来源类型的字母徽标。不使用第三方商标图形。
class ProviderMark extends StatelessWidget {
  const ProviderMark({
    super.key,
    required this.mark,
    required this.hue,
    this.size = 38,
  });
  final String mark;
  final double hue;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final bg = HSLColor.fromAHSL(1, hue, .5, c.isDark ? .26 : .9).toColor();
    final fg = c.tintInk(hue);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * .3),
      ),
      child: Text(
        mark,
        style: TextStyle(
          fontSize: size * .44,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

class HubPill extends StatelessWidget {
  const HubPill({super.key, required this.label, this.icon, this.color});
  final String label;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final fg = color ?? c.fg2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: (color ?? c.fg).withValues(alpha: .08),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// 小号胶囊按钮。[filled] 为主操作。
class HubButton extends StatelessWidget {
  const HubButton({
    super.key,
    required this.label,
    required this.onTap,
    this.filled = false,
    this.icon,
  });
  final String label;
  final VoidCallback? onTap;
  final bool filled;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final fg = filled ? c.bg : c.fg;
    return Pressable(
      onTap: onTap,
      scale: .94,
      child: GlassCard(
        height: 32,
        radius: 16,
        color: filled ? c.fg : c.fg.withValues(alpha: .08),
        // 实心的主按钮保持实心，只有普通按钮变玻璃。
        glassColor: filled ? null : c.surfaceHigh,
        solid: filled,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 在线状态点，[pulse] 时外圈缓慢呼吸。
class StatusDot extends StatefulWidget {
  const StatusDot({super.key, required this.color, this.pulse = false});
  final Color color;
  final bool pulse;

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 14,
    // 呼吸一直在动：单独成层，并且只重绘不重建。逐帧重建会让外层的
    // LayoutBuilder 跟着重排，连带重画所在的整页。
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _StatusDotPainter(
          color: widget.color,
          pulse: widget.pulse ? _c : null,
        ),
      ),
    ),
  );
}

class _StatusDotPainter extends CustomPainter {
  _StatusDotPainter({required this.color, required this.pulse})
    : super(repaint: pulse);
  final Color color;
  final Animation<double>? pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final t = pulse?.value;
    if (t != null) {
      canvas.drawCircle(
        center,
        (7 + 7 * t) / 2,
        Paint()..color = color.withValues(alpha: .35 * (1 - t)),
      );
    }
    canvas.drawCircle(center, 3.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_StatusDotPainter old) =>
      old.color != color || old.pulse != pulse;
}

/// 横向滚动的筛选标签。
class HubChips extends StatelessWidget {
  const HubChips({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
  });
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: labels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final on = i == index;
          return Pressable(
            scale: .94,
            onTap: () => onChanged(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? c.fg : c.surface,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                labels[i],
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  color: on ? c.bg : c.fg2,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
