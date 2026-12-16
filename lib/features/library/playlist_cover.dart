import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';

/// 歌单封面：前四首不同封面拼成 2×2；不足四张时一张铺满，空歌单显示音符。
class PlaylistCover extends StatelessWidget {
  const PlaylistCover({
    super.key,
    required this.covers,
    this.radius = 12,
    this.favorites = false,
  });

  final List<CoverArt> covers;
  final double radius;

  /// 「我喜欢」用心形底图，和普通歌单区分。
  final bool favorites;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final Widget body;
    if (favorites) {
      body = DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF2A7B8), Color(0xFFB4506E)],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) => Center(
            child: Icon(
              Icons.favorite_rounded,
              color: const Color(0xFFFFFFFF),
              size: box.maxWidth * .34,
            ),
          ),
        ),
      );
    } else if (covers.isEmpty) {
      body = ColoredBox(
        color: c.surfaceHigh,
        child: LayoutBuilder(
          builder: (context, box) => Center(
            child: Icon(
              Icons.music_note_rounded,
              color: c.fg3,
              size: box.maxWidth * .3,
            ),
          ),
        ),
      );
    } else if (covers.length < 4) {
      body = CoverImage(covers.first, radius: 0, border: false);
    } else {
      body = Column(
        children: [
          for (final row in const [0, 2])
            Expanded(
              child: Row(
                children: [
                  for (final col in const [0, 1])
                    Expanded(
                      child: CoverImage(
                        covers[row + col],
                        radius: 0,
                        border: false,
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(aspectRatio: 1, child: body),
    );
  }
}
