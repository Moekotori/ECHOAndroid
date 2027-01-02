import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/widgets.dart';

import '../../design/motion.dart';
import '../../design/visual_ticks.dart';

/// 只移动放不下的歌名，拖动手势仍由播放条接收。
class MiniTrackTitle extends StatelessWidget {
  const MiniTrackTitle(
    this.title, {
    super.key,
    required this.style,
    required this.playing,
  });

  final String title;
  final TextStyle style;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      title,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!playing ||
        Motion.reduced(context) ||
        MotionPreference.calmOf(context)) {
      return label;
    }
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedWidth || box.maxWidth == 0) return label;
        final direction = Directionality.of(context);
        var font = DefaultTextStyle.of(context).style.merge(style);
        if (MediaQuery.boldTextOf(context)) {
          font = font.copyWith(fontWeight: FontWeight.bold);
        }
        final width = TextPainter.computeWidth(
          text: TextSpan(text: title, style: font),
          textDirection: direction,
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: 1,
        );
        final distance = width - box.maxWidth;
        if (distance <= 0) return label;
        return RepaintBoundary(
          child: ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              minWidth: 0,
              maxWidth: double.infinity,
              fit: OverflowBoxFit.deferToChild,
              child: _TitleTravel(
                key: ValueKey(title),
                distance: direction == TextDirection.rtl ? distance : -distance,
                child: label,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TitleTravel extends StatefulWidget {
  const _TitleTravel({super.key, required this.distance, required this.child});

  final double distance;
  final Widget child;

  @override
  State<_TitleTravel> createState() => _TitleTravelState();
}

class _TitleTravelState extends State<_TitleTravel>
    with VisualTicks<_TitleTravel>, VisualLoop<_TitleTravel> {
  // 每秒 28 个逻辑像素，首尾各停留 1.2 秒，长歌名也能按相同速度读完。
  static const _holdMs = 1200;
  int get _travelMs => (widget.distance.abs() * 1000 / 28).ceil();

  @override
  Duration get cycle => Duration(milliseconds: 2 * (_holdMs + _travelMs));

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: phase,
    child: widget.child,
    builder: (context, value, child) {
      final leg = value * 2;
      final progress =
          ((leg % 1) * (_holdMs + _travelMs) - _holdMs).clamp(0, _travelMs) /
          _travelMs;
      return Transform.translate(
        offset: Offset(
          widget.distance * (leg < 1 ? progress : 1 - progress),
          0,
        ),
        child: child,
      );
    },
  );
}
