import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';

/// 「手帐拼贴」的纸和笔：一支墨色、一个印章色，再加胶带和荧光笔。
abstract final class ScrapbookInk {
  static const paper = Color(0xFFF5F0E6);
  static const ink = Color(0xFF2A2732);
  static const spot = Color(0xFFD4553A);
  static const print = Color(0xFFFFFDF8);
  static const tape = Color(0xFF9DB8A5);
  static const marker = Color(0xFFF6D769);
  static const ticket = Color(0xFFECE2CF);

  /// 横线本的淡蓝格线和左侧红色页边线。
  static const rule = Color(0x2E2F5FA8);
  static const margin = Color(0x73D4553A);

  static const hand = 'EchoHand';
  static const handFallback = ['EchoUiSC'];

  static Color soft(double alpha) => ink.withValues(alpha: alpha);
}

/// 荧光笔涂底：[on] 时从左往右涂满文字下半截，取消时淡掉。
class ScrapbookMarker extends StatelessWidget {
  const ScrapbookMarker({
    super.key,
    required this.on,
    required this.child,
    this.height = 11,
    this.bottom = 4,
    this.color = ScrapbookInk.marker,
  });

  final bool on;
  final Widget child;
  final double height, bottom;
  final Color color;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: -3,
        right: -3,
        bottom: bottom,
        height: height,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: on ? 1 : 0),
          duration: Motion.of(context, const Duration(milliseconds: 700)),
          curve: const Cubic(.3, .8, .3, 1),
          builder: (context, t, _) => t == 0
              ? const SizedBox.shrink()
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: t,
                    child: Transform(
                      transform: Matrix4.skewX(-.14),
                      alignment: Alignment.center,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: .85 * t.clamp(0, 1)),
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(2),
                            topRight: Radius.circular(6),
                            bottomRight: Radius.circular(3),
                            bottomLeft: Radius.circular(5),
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
        ),
      ),
      child,
    ],
  );
}
