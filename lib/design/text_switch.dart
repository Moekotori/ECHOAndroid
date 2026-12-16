import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';

/// 一行小字的次级切换：没有底板和滑块，选中项用前景色加粗，其余淡色。
/// 放在页头标签下面，例如曲库来源。
class TextSwitch extends StatelessWidget {
  const TextSwitch({
    super.key,
    required this.segments,
    required this.index,
    required this.onChanged,
    this.height = 40,
  });

  /// (标题, 附注)，附注用小号数字显示，例如曲目数。
  final List<(String, String?)> segments;
  final int index;
  final ValueChanged<int> onChanged;
  final double height;

  /// 每项左右的留白；首项文字离本控件左边缘这么远。
  static const inset = 8.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final base = DefaultTextStyle.of(context).style;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < segments.length; i++)
          Flexible(
            child: Semantics(
              button: true,
              selected: i == index,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: SizedBox(
                  height: height,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: inset),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: AnimatedDefaultTextStyle(
                            duration: Motion.of(context, Motion.medium),
                            style: base.copyWith(
                              fontSize: 14,
                              height: height / 14,
                              color: i == index ? c.fg : c.fg3,
                              fontWeight: i == index
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                            child: Text(
                              segments[i].$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        if (segments[i].$2 case final note?) ...[
                          const SizedBox(width: 5),
                          Text(
                            note,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: c.fg3,
                              fontWeight: FontWeight.w500,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
