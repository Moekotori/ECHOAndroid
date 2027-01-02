import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../adaptive_layout.dart';
import '../colors.dart';
import 'art.dart';
import 'companion.dart';

/// 竖屏并排摆放封面和画中场景，Hero 只带走左边的封面。
/// 横屏简介与封面已并排，保留页面原有的紧凑布局。
class SpringDetail extends StatelessWidget {
  const SpringDetail({
    super.key,
    required this.artwork,
    required this.size,
    this.concert = false,
  });
  final Widget artwork;
  final double size;
  final bool concert;

  @override
  Widget build(BuildContext context) {
    if (!EchoColors.of(context).springChime ||
        useLandscapeLayout(context, minWidth: 520)) {
      return Center(
        child: SizedBox.square(dimension: size, child: artwork),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(488.0, constraints.maxWidth - 28);
        final side = width * .53;
        return Center(
          child: SizedBox(
            width: width,
            height: side,
            child: Row(
              children: [
                SizedBox.square(dimension: side, child: artwork),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ClipRect(
                        child: Align(
                          heightFactor: .5,
                          alignment: concert
                              ? Alignment.topCenter
                              : Alignment.bottomCenter,
                          child: const AspectRatio(
                            aspectRatio: 4,
                            child: SpringArt(
                              'nameplates',
                              night: 'gold-letters',
                              decodeWidth: 768,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      // 原画最左侧是留白。只裁这部分，保留右侧的灯笼和衣袖。
                      AspectRatio(
                        aspectRatio: 1.28,
                        child: SpringCompanion(
                          response: concert
                              ? SpringResponse.sing
                              : SpringResponse.letters,
                          child: SpringArt(
                            concert ? 'spring-concert' : 'lantern-fair',
                            night: concert ? 'moon-concert' : 'moon-album',
                            fit: BoxFit.cover,
                            alignment: Alignment.centerRight,
                            decodeWidth: 864,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
