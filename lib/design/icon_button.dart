import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'pressable.dart';
import 'swap.dart';

class EchoIconButton extends StatelessWidget {
  const EchoIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 40,
    this.iconSize = 23,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size, iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .86,
    onTap: onTap,
    semanticLabel: label,
    child: SizedBox.square(
      dimension: size,
      child: SwapIcon(
        icon,
        size: iconSize,
        color: color ?? EchoColors.of(context).fg,
      ),
    ),
  );
}
