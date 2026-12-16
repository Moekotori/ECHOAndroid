import 'package:material_ui/material_ui.dart';

import 'lyrics_backdrop.dart';

/// 播放页里叠在封面背景之上的歌词背景，随翻到歌词页的进度 [reveal] 淡入。
/// 完全回到封面页时不建背景，背景里的动画时钟一并释放。
class LyricsBackdropLayer extends StatelessWidget {
  const LyricsBackdropLayer({
    super.key,
    required this.backdrop,
    required this.scene,
    required this.reveal,
  });

  final LyricsBackdrop backdrop;
  final LyricsBackdropScene scene;

  /// 0 为封面页，1 为歌词页。
  final double reveal;

  @override
  Widget build(BuildContext context) {
    if (reveal <= 0) return const SizedBox.shrink();
    final layer = RepaintBoundary(
      child: KeyedSubtree(
        key: ValueKey(backdrop),
        child: backdrop.build(context, scene),
      ),
    );
    return reveal >= 1 ? layer : Opacity(opacity: reveal, child: layer);
  }
}
