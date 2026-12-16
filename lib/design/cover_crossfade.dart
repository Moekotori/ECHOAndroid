import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'cover_art.dart';
import 'motion.dart';

/// 换封面：先把新封面读好解码，再让它在旧封面上淡入。旧封面垫在下面保持不透明，
/// 中途不会两张都半透明、透出底色。
class CoverCrossfade extends StatefulWidget {
  const CoverCrossfade({
    super.key,
    required this.cover,
    required this.builder,
    this.duration = Motion.medium,
    this.curve = Curves.easeOut,
  });

  final CoverArt cover;
  final Widget Function(BuildContext context, CoverArt cover) builder;
  final Duration duration;
  final Curve curve;

  @override
  State<CoverCrossfade> createState() => _CoverCrossfadeState();
}

class _CoverCrossfadeState extends State<CoverCrossfade>
    with SingleTickerProviderStateMixin {
  /// 新封面读得慢时最多等这么久，到点先用生成图换上。
  static const _wait = Duration(milliseconds: 360);

  late final _fade = AnimationController(vsync: this, value: 1)
    ..addStatusListener(_onFade);
  late final _opacity = CurvedAnimation(parent: _fade, curve: widget.curve);
  late CoverArt _shown = widget.cover;
  CoverArt? _behind;
  double _pixels = 0;
  int _request = 0;

  @override
  void didUpdateWidget(CoverCrossfade old) {
    super.didUpdateWidget(old);
    _opacity.curve = widget.curve;
    if (old.cover != widget.cover) _swapTo(widget.cover);
  }

  Future<void> _swapTo(CoverArt next) async {
    final request = ++_request;
    if (next == _shown) return;
    await CoverImage.preload(
      context,
      next,
      _pixels,
    ).timeout(_wait, onTimeout: () {});
    if (!mounted || request != _request) return;
    final duration = Motion.of(context, widget.duration);
    setState(() {
      // 上一次淡入没过半就被打断时，原来垫底的那张还占大头，留着它。
      var behind = _behind != null && _fade.value < .5 ? _behind : _shown;
      if (behind == next) behind = _shown;
      _behind = duration == Duration.zero ? null : behind;
      _shown = next;
    });
    _fade.duration = duration;
    _fade.forward(from: duration == Duration.zero ? 1 : 0);
  }

  void _onFade(AnimationStatus status) {
    if (status.isCompleted && _behind != null && mounted) {
      setState(() => _behind = null);
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _pixels =
          math.min(box.maxWidth, box.maxHeight) *
          MediaQuery.devicePixelRatioOf(context);
      final behind = _behind;
      // 两层同一种包法并带键：淡入结束撤掉底层时，上层元素原样保留，不重新读图。
      return Stack(
        fit: StackFit.expand,
        children: [
          if (behind != null)
            FadeTransition(
              key: ValueKey(behind),
              opacity: kAlwaysCompleteAnimation,
              child: widget.builder(context, behind),
            ),
          FadeTransition(
            key: ValueKey(_shown),
            opacity: _opacity,
            child: widget.builder(context, _shown),
          ),
        ],
      );
    },
  );
}
