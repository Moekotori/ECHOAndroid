import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';

/// 「还原」：有改动时淡入，点按写回默认值；没有改动时不占交互。
class RestoreButton extends StatelessWidget {
  const RestoreButton({
    super.key,
    required this.visible,
    required this.onTap,
    this.label,
  });
  final String? label;
  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final text = label ?? context.l10n.balanceRestore;
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Motion.of(context, Motion.fast),
        child: Pressable(
          scale: .94,
          onTap: onTap,
          semanticLabel: text,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.undo_rounded, size: 16, color: c.fg2),
                const SizedBox(width: 4),
                Text(text, style: TextStyle(fontSize: 14, color: c.fg2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
