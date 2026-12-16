import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';

/// 均衡器页顶部的大字读数。平时显示预设名，拖动时换成频段与增益；
/// 两层之间带一点上下位移和模糊交叉淡变。
class EqReadout extends StatefulWidget {
  const EqReadout({
    super.key,
    required this.live,
    required this.idleKicker,
    required this.idleTitle,
    required this.idleMeta,
    required this.liveKicker,
    required this.liveValue,
    this.liveGain = 0,
    required this.liveMeta,
  });

  final bool live;
  final String idleKicker, idleTitle, liveKicker, liveValue, liveMeta;
  final Widget idleMeta;

  /// 拖动中的增益，用来决定数字向上还是向下滚。
  final double liveGain;

  @override
  State<EqReadout> createState() => _EqReadoutState();
}

class _EqReadoutState extends State<EqReadout>
    with SingleTickerProviderStateMixin {
  bool _rollUp = true;
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    reverseDuration: const Duration(milliseconds: 420),
    value: widget.live ? 1 : 0,
  );
  late final _t = CurvedAnimation(
    parent: _c,
    curve: Motion.emphasized,
    reverseCurve: Motion.emphasized.flipped,
  );

  @override
  void didUpdateWidget(EqReadout old) {
    super.didUpdateWidget(old);
    if (widget.liveGain != old.liveGain) {
      _rollUp = widget.liveGain > old.liveGain;
    }
    if (widget.live == old.live) return;
    if (Motion.reduced(context)) {
      _c.value = widget.live ? 1 : 0;
    } else if (widget.live) {
      _c.forward();
    } else {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final kicker = TextStyle(
      fontSize: 12,
      height: 16 / 12,
      letterSpacing: .4,
      color: c.fg3,
    );
    const big = TextStyle(
      fontSize: 40,
      height: 52 / 40,
      fontWeight: FontWeight.w600,
      letterSpacing: -.8,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final idle = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.idleKicker, style: kicker),
        SizedBox(
          height: 52,
          child: _SwapText(widget.idleTitle, style: big.copyWith(color: c.fg)),
        ),
        widget.idleMeta,
      ],
    );
    final live = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.liveKicker, style: kicker),
        SizedBox(
          height: 52,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              _Rolling(
                widget.liveValue,
                up: _rollUp,
                style: big.copyWith(color: c.fg),
              ),
              const SizedBox(width: 4),
              Text(
                'dB',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  color: c.fg2,
                ),
              ),
            ],
          ),
        ),
        Text(
          widget.liveMeta,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: kicker.copyWith(letterSpacing: 0),
        ),
      ],
    );
    return SizedBox(
      height: 88,
      child: AnimatedBuilder(
        animation: _t,
        builder: (context, _) {
          final t = _t.value;
          return Stack(
            children: [
              if (t < 1) _layer(idle, 1 - t, -10 * t),
              if (t > 0) _layer(live, t, 10 * (1 - t)),
            ],
          );
        },
      ),
    );
  }

  Widget _layer(Widget child, double opacity, double dy) {
    final blur = (1 - opacity) * 4;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: opacity < .5,
        child: Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: blur > .05
                ? ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                    child: child,
                  )
                : child,
          ),
        ),
      ),
    );
  }
}

/// 换字时旧字上移淡出、新字从下方带模糊滑入。
class _SwapText extends StatelessWidget {
  const _SwapText(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, const Duration(milliseconds: 460)),
    reverseDuration: Motion.of(context, const Duration(milliseconds: 220)),
    switchInCurve: Motion.emphasized,
    switchOutCurve: Curves.easeInCubic,
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.centerLeft,
      children: [...previous, ?current],
    ),
    transitionBuilder: (child, a) {
      final incoming = child.key == ValueKey(text);
      return AnimatedBuilder(
        animation: a,
        child: child,
        builder: (context, child) {
          final t = a.value;
          final blur = (1 - t) * 3;
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, (1 - t) * (incoming ? 14 : -10)),
              child: blur > .05
                  ? ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                      child: child,
                    )
                  : child,
            ),
          );
        },
      );
    },
    // 长名称（如「Harman 头戴 2018」）整体缩小以放进一行，不截断。
    child: FittedBox(
      key: ValueKey(text),
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(text, maxLines: 1, style: style),
    ),
  );
}

/// 数值变化时像计数器一样滚动：调高时新数从下方滚上来，调低时从上方落下。
class _Rolling extends StatelessWidget {
  const _Rolling(this.text, {required this.up, required this.style});
  final String text;
  final bool up;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 220)),
      switchInCurve: Motion.emphasized,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, a) {
        final incoming = child.key == ValueKey(text);
        final from = (incoming ? 1 : -1) * (up ? .55 : -.55);
        return FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(
              begin: Offset(0, from),
              end: Offset.zero,
            ).animate(a),
            child: child,
          ),
        );
      },
      child: Text(text, key: ValueKey(text), style: style),
    ),
  );
}
