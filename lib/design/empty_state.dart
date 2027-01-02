import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'spring_chime/art.dart';
import 'motion.dart';
import 'pressable.dart';
import 'stagger.dart';

/// 列表为空、搜索无结果时的占位：一枚浅色线性图标、一句标题、一行说明，
/// 最多两个就地操作。整页用默认尺寸；底部弹层、选择器里用 [dense]。
class EchoEmptyState extends StatelessWidget {
  const EchoEmptyState({
    super.key,
    required this.title,
    this.icon,
    this.detail,
    this.action,
    this.onAction,
    this.secondary,
    this.onSecondary,
    this.dense = false,
  });

  final IconData? icon;
  final String title;
  final String? detail;

  /// 主要操作，浅底胶囊。
  final String? action;
  final VoidCallback? onAction;

  /// 次要操作，纯文字。
  final String? secondary;
  final VoidCallback? onSecondary;

  /// 弹层与选择器：不显示图标，留白更小。
  final bool dense;

  /// 放进 [CustomScrollView]：接在页头下方，离顶部留出约一成屏高。
  Widget sliver() => SliverToBoxAdapter(
    child: Builder(
      builder: (context) => Padding(
        padding: EdgeInsets.only(top: MediaQuery.sizeOf(context).height * .08),
        child: this,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final glyph = dense ? null : icon;
    return StaggerIn(
      order: 0,
      child: Padding(
        padding: dense
            ? const EdgeInsets.fromLTRB(24, 20, 24, 20)
            : const EdgeInsets.fromLTRB(40, 48, 40, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (glyph != null) ...[
                  if (c.springChime &&
                      (glyph == Icons.history_rounded ||
                          glyph == Icons.library_music_outlined))
                    SpringArt(
                      glyph == Icons.history_rounded ? 'nap' : 'waiting',
                      width: 168,
                    )
                  else
                    Icon(glyph, size: 30, color: c.fg3),
                  const SizedBox(height: 14),
                ],
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: dense ? 14 : 15.5,
                    height: 1.35,
                    fontWeight: dense ? FontWeight.w500 : FontWeight.w600,
                    color: dense ? c.fg2 : c.fg,
                  ),
                ),
                if (detail case final detail?) ...[
                  SizedBox(height: dense ? 4 : 6),
                  Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: dense ? 12.5 : 13,
                      height: 1.5,
                      color: c.fg3,
                    ),
                  ),
                ],
                if (action != null || secondary != null)
                  SizedBox(height: dense ? 12 : 18),
                if (action case final action?)
                  _Capsule(label: action, onTap: onAction),
                if (secondary case final secondary?)
                  Pressable(
                    scale: .96,
                    onTap: onSecondary,
                    semanticLabel: secondary,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        12,
                        action == null ? 4 : 12,
                        12,
                        4,
                      ),
                      child: Text(
                        secondary,
                        style: TextStyle(fontSize: 13.5, color: c.fg2),
                      ),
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

class _Capsule extends StatelessWidget {
  const _Capsule({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(
          color: c.surfaceHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: onTap == null ? c.fg3 : c.fg,
          ),
        ),
      ),
    );
  }
}
