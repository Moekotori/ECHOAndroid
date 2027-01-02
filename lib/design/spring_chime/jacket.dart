import 'package:material_ui/material_ui.dart';

import '../colors.dart';
import 'art.dart';

enum SpringFrame { player, current, detail }

/// 相框开口为原图的 80%（花框）或 88%（细框）。只让缝线压住一圈出血边。
class SpringJacket extends StatelessWidget {
  const SpringJacket({
    super.key,
    required this.child,
    this.frame = SpringFrame.player,
  });

  final Widget child;
  final SpringFrame frame;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final player = frame == SpringFrame.player;
    final scale = player ? .81 : .89;
    final (day, night) = switch (frame) {
      SpringFrame.current => ('blossom-frame', 'rose-frame'),
      SpringFrame.detail => ('square-frame', 'moon-frame'),
      SpringFrame.player => ('lucky-frame', 'glow-frame'),
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        FractionallySizedBox(
          widthFactor: scale,
          heightFactor: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(player ? 12 : 7),
              boxShadow: [
                BoxShadow(
                  color: c.isDark
                      ? const Color(0x66090318)
                      : const Color(0x38a02e47),
                  blurRadius: player ? 24 : 12,
                  offset: Offset(0, player ? 9 : 5),
                ),
              ],
            ),
            child: child,
          ),
        ),
        IgnorePointer(
          // 横排里切歌只更换相框，封面的大小和位置不动。
          child: Transform.scale(
            scale: frame == SpringFrame.current ? 1.1 : 1,
            child: SpringArt(
              day,
              night: night,
              decodeWidth: player ? 960 : 576,
            ),
          ),
        ),
      ],
    );
  }
}
