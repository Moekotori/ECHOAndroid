import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// 直通状态与格式并排显示，只用字色区分。
class BitPerfectBadge extends StatelessWidget {
  const BitPerfectBadge({super.key, this.fontSize = 11});

  final double fontSize;

  static const gold = Color(0xffefcf93);

  static Color accent(BuildContext context) =>
      EchoColors.of(context).isDark ? gold : const Color(0xff8b601b);

  @override
  Widget build(BuildContext context) => Text(
    'Bit-Perfect',
    maxLines: 1,
    style: TextStyle(
      color: accent(context),
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.2,
      letterSpacing: .2,
    ),
  );
}
