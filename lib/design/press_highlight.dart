import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// 列表行的按下反馈：按下时铺一层淡色，松开后慢慢退掉。行本身不缩放，避免整张卡片晃动。
class PressHighlight extends StatefulWidget {
  const PressHighlight({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final String? semanticLabel;

  @override
  State<PressHighlight> createState() => _PressHighlightState();
}

class _PressHighlightState extends State<PressHighlight>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 70),
    reverseDuration: const Duration(milliseconds: 320),
  );

  void _up() {
    if (_c.value < 1 && _c.status == AnimationStatus.forward) {
      _c.forward().whenCompleteOrCancel(() {
        if (mounted) _c.reverse();
      });
    } else {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final fill = EchoColors.of(context).fg.withValues(alpha: .06);
    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _c.forward() : null,
        onTapUp: enabled ? (_) => _up() : null,
        onTapCancel: enabled ? () => _c.reverse() : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) => DecoratedBox(
            decoration: BoxDecoration(
              color: Color.lerp(fill.withValues(alpha: 0), fill, _c.value),
            ),
            child: child,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
