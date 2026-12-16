import 'package:material_ui/material_ui.dart';

import 'artist_info.dart';

/// 艺人照片。加载完成前显示 [fallback]（专辑封面），加载后在其上淡入，不硬切。
class ArtistPortrait extends StatelessWidget {
  const ArtistPortrait({
    super.key,
    required this.source,
    required this.fallback,
  });

  final ArtistPortraitSource? source;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final portrait = source;
    if (portrait == null) return fallback;
    return Image.network(
      portrait.image.toString(),
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      frameBuilder: (_, child, frame, synchronous) {
        if (synchronous) return child;
        return Stack(
          fit: StackFit.expand,
          children: [
            fallback,
            AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOut,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
