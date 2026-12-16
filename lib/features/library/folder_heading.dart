import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'format_badge.dart';
import 'track.dart';

/// 文件夹详情的页头：左边几张错开叠放的封面，右边上级路径、文件夹名和统计。
class FolderHeading extends StatelessWidget {
  const FolderHeading({
    super.key,
    required this.title,
    required this.path,
    required this.covers,
    required this.meta,
    this.quality,
  });

  final String title;

  /// 文件夹在曲库里的相对路径，如 `Music/华语/周杰伦/`；只显示上级部分。
  final String path;
  final List<CoverArt> covers;
  final String meta;

  /// 文件夹里的歌都是同一种格式时显示格式标签。
  final AudioQuality? quality;

  /// 上级目录，过深时只留最后两层。
  static String parentOf(String path) {
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.length < 2) return '';
    final parents = parts.sublist(0, parts.length - 1);
    return [
      if (parents.length > 2) '…',
      ...parents.skip(parents.length > 2 ? parents.length - 2 : 0),
    ].join('  /  ');
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final parent = parentOf(path);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        children: [
          FolderCoverStack(covers: covers),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (parent.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      parent,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: c.fg3,
                      ),
                    ),
                  ),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 24,
                    height: 1.18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.5,
                    color: c.fg,
                  ),
                ),
                const SizedBox(height: 9),
                Row(
                  children: [
                    if (quality case final q?) ...[
                      FormatBadge(q),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: c.fg3,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 最多三张封面向右错开叠放，后面的依次缩小、沉进底色，像一摞唱片。
class FolderCoverStack extends StatelessWidget {
  const FolderCoverStack({super.key, required this.covers, this.size = 108});

  final List<CoverArt> covers;
  final double size;

  static const _step = 15.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final shown = covers.take(3).toList();
    final back = shown.length - 1;
    return SizedBox(
      width: size + _step * back,
      height: size,
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          for (var i = back; i >= 0; i--)
            PositionedDirectional(
              start: _step * i,
              child: Transform.scale(
                scale: 1 - .08 * i,
                alignment: AlignmentDirectional.centerEnd,
                child: SizedBox.square(
                  dimension: size,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: i == 0
                          ? null
                          : c.bg.withValues(alpha: i == 1 ? .42 : .64),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(
                              0xff000000,
                            ).withValues(alpha: i == 0 ? .30 : .16),
                            blurRadius: 22,
                            spreadRadius: -8,
                            offset: const Offset(-4, 10),
                          ),
                        ],
                      ),
                      child: CoverImage(shown[i], radius: 12),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 页头下的一行小胶囊：播放、随机。
class FolderActions extends StatelessWidget {
  const FolderActions({
    super.key,
    required this.playIcon,
    required this.playLabel,
    required this.onPlay,
    required this.onShuffle,
  });

  final IconData playIcon;
  final String playLabel;
  final VoidCallback onPlay, onShuffle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
    child: Row(
      children: [
        FolderCapsule(
          icon: playIcon,
          label: playLabel,
          primary: true,
          onTap: onPlay,
        ),
        const ActionDivider(),
        FolderCapsule(
          icon: Icons.shuffle_rounded,
          label: context.l10n.shuffleShort,
          onTap: onShuffle,
        ),
      ],
    ),
  );
}

/// 无底色的文字动作：主操作用正文色，次操作淡一级。和专辑页的播放、随机同一种样子。
class FolderCapsule extends StatelessWidget {
  const FolderCapsule({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final tone = primary ? c.fg : c.fg2;
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        height: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: Row(
              key: ValueKey(label),
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: primary ? 22 : 18, color: tone),
                SizedBox(width: primary ? 4 : 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: .2,
                    color: tone,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 两个文字动作之间的细竖线。
class ActionDivider extends StatelessWidget {
  const ActionDivider({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 14,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: EchoColors.of(context).fg.withValues(alpha: .14),
  );
}
