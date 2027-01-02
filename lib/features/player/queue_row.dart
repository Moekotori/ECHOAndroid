import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/eq_bars.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/swap.dart';

/// 队列里一首歌相对当前曲目的位置：播过的变淡，当前的有浅底和跳动的均衡条。
enum QueuePlace { past, current, upcoming }

/// 播放队列的一行。样例队列和 Android 原生队列共用，行高固定，
/// 打开时可以按行高直接定位到「上两首」。换歌时浅底、变淡和均衡条都渐变交接。
class QueueRow extends StatelessWidget {
  const QueueRow({
    super.key,
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.place,
    this.playing = false,
    this.duration,
    this.trailing,
    this.onTap,
  });

  static const height = 68.0;

  final CoverArt cover;
  final String title, subtitle;
  final QueuePlace place;

  /// 当前曲目是否在出声：均衡条跳动或静止。
  final bool playing;
  final String? duration;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final current = place == QueuePlace.current;
    final motion = Motion.of(context, Motion.medium);
    final row = SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.only(left: 12, right: 8),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 52,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverImage(cover, radius: 6),
                  Swap(
                    child: current
                        ? DecoratedBox(
                            key: const ValueKey('eq'),
                            decoration: BoxDecoration(
                              color: const Color(0x59000000),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Center(
                              child: EqBars(
                                playing: playing,
                                size: const Size(16, 18),
                              ),
                            ),
                          )
                        : const SizedBox.expand(key: ValueKey('none')),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: motion,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 21 / 15.5,
                      fontWeight: current ? FontWeight.w600 : FontWeight.w500,
                      color: c.fg,
                    ),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      color: c.fg2,
                    ),
                  ),
                ],
              ),
            ),
            if (current &&
                c.springChime &&
                MediaQuery.sizeOf(context).width >= 360)
              const SpringArt(
                'humming',
                width: 54,
                height: 34,
                fit: BoxFit.cover,
                alignment: Alignment.centerRight,
                decodeWidth: 280,
              ),
            if (duration case final duration?)
              Padding(
                padding: const EdgeInsets.only(left: 10, right: 6),
                child: Text(
                  duration,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: c.fg3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ?trailing,
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: AnimatedContainer(
        duration: motion,
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: current
              ? c.fg.withValues(alpha: c.isDark ? .08 : .05)
              : c.fg.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(16),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: PressHighlight(
            onTap: onTap,
            semanticLabel: title,
            child: AnimatedOpacity(
              duration: motion,
              curve: Curves.easeOut,
              opacity: place == QueuePlace.past ? .45 : 1,
              child: row,
            ),
          ),
        ),
      ),
    );
  }
}
