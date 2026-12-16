import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';

/// 迷你栏里的输出标签。USB 输出用金色：极淡的金色底、带一点光泽的金字；
/// 系统输出保持中性灰。
class OutputBadge extends StatelessWidget {
  const OutputBadge({
    super.key,
    required this.label,
    required this.usb,
    this.icon,
  });
  final String label;
  final bool usb;

  /// 不传时按输出类型选 USB 或扬声器图标。
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon ?? (usb ? Icons.usb_rounded : Icons.speaker_rounded),
          size: 11,
          color: usb ? const Color(0xFFFFFFFF) : c.fg,
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            letterSpacing: .2,
            height: 1.2,
            color: usb ? const Color(0xFFFFFFFF) : c.fg,
          ),
        ),
      ],
    );

    if (!usb) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: c.fg.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(6),
        ),
        child: content,
      );
    }

    final gold = c.isDark ? _Gold.dark : _Gold.light;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: gold.fill,
        borderRadius: BorderRadius.circular(6),
      ),
      // 白色内容经渐变着色，得到斜向的金属光泽。
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gold.ink,
          stops: const [0, .5, 1],
        ).createShader(rect),
        child: content,
      ),
    );
  }
}

class _Gold {
  const _Gold(this.fill, this.ink);
  final Color fill;
  final List<Color> ink;

  static const light = _Gold(Color(0x1FC9A040), [
    Color(0xFFB8892A),
    Color(0xFF94681A),
    Color(0xFFB8892A),
  ]);

  static const dark = _Gold(Color(0x26D9B25A), [
    Color(0xFFEDD08A),
    Color(0xFFCFA548),
    Color(0xFFEDD08A),
  ]);
}
