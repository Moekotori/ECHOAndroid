import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'pressable.dart';
import 'swap.dart';

/// 弹层底部的胶囊按钮。主按钮实底，次按钮浅底；[busy] 时主按钮换成转圈。
/// [danger] 是删除一类的确认：警示色文字配同色淡底。
class SheetButton extends StatelessWidget {
  const SheetButton({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.danger = false,
    this.busy = false,
  });

  final String label;

  /// 为空时按钮变淡且不响应。
  final VoidCallback? onTap;
  final bool primary;
  final bool danger;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = danger
        ? EchoColors.danger
        : primary
        ? c.bg
        : c.fg;
    final enabled = onTap != null && !busy;
    return Pressable(
      scale: .92,
      onTap: enabled ? onTap : null,
      semanticLabel: label,
      child: AnimatedOpacity(
        opacity: enabled || busy ? 1 : .45,
        duration: const Duration(milliseconds: 160),
        child: Container(
          height: 38,
          constraints: const BoxConstraints(minWidth: 76),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: danger
                ? EchoColors.danger.withValues(alpha: c.isDark ? .18 : .1)
                : primary
                ? c.fg
                : c.surfaceHigh,
            borderRadius: BorderRadius.circular(19),
          ),
          // 宽度贴合文字；放在 Column 等宽松约束里也不会撑满。
          child: Center(
            widthFactor: 1,
            child: Swap(
              pop: true,
              child: busy
                  ? SizedBox.square(
                      key: const ValueKey('busy'),
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ink,
                      ),
                    )
                  : Text(
                      label,
                      key: const ValueKey('label'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: primary || danger
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: ink,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
