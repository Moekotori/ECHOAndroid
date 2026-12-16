import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import 'phosphor_tone.dart';

/// 荧光屏上的封面：转成单色绿，叠一层粗扫描线；新封面出现时像电子束一样
/// 从上往下逐行扫出来，扫描前沿带一道亮线。按住显示原色，双击收藏。
///
/// 换歌时用新的 key 重建即可重新扫一遍。
class PhosphorCover extends StatefulWidget {
  const PhosphorCover({
    super.key,
    required this.child,
    required this.size,
    this.onDoubleTap,
  });

  final Widget child;
  final double size;
  final VoidCallback? onDoubleTap;

  @override
  State<PhosphorCover> createState() => _PhosphorCoverState();
}

class _PhosphorCoverState extends State<PhosphorCover>
    with SingleTickerProviderStateMixin {
  var _color = false;
  late final AnimationController _scan = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );

  // 亮度取 Rec.601 权重，映射到荧光绿；暗部抬一点，免得整张糊成黑块。
  static const _green = ColorFilter.matrix([
    .10, .20, .04, 0, 4, //
    .30, .59, .11, 0, 14,
    .14, .27, .05, 0, 6,
    0, 0, 0, 1, 0,
  ]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scan.isDismissed) {
      Motion.reduced(context) ? _scan.value = 1 : _scan.forward();
    }
  }

  @override
  void dispose() {
    _scan.dispose();
    super.dispose();
  }

  void _hold(bool on) {
    if (_color != on) setState(() => _color = on);
  }

  @override
  Widget build(BuildContext context) {
    final image = AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      child: _color
          ? KeyedSubtree(key: const ValueKey(true), child: widget.child)
          : ColorFiltered(
              key: const ValueKey(false),
              colorFilter: _green,
              child: widget.child,
            ),
    );
    return GestureDetector(
      onDoubleTap: widget.onDoubleTap,
      onLongPressStart: (_) => _hold(true),
      onLongPressEnd: (_) => _hold(false),
      onLongPressCancel: () => _hold(false),
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedBuilder(
              animation: _scan,
              child: image,
              builder: (context, child) {
                final t = Curves.easeInOutSine.transform(_scan.value);
                if (t >= 1) return child!;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: t,
                        child: child,
                      ),
                    ),
                    // 电子束的前沿。
                    Positioned(
                      left: 0,
                      right: 0,
                      top: (widget.size * t - 1.5).clamp(0, widget.size - 3),
                      height: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: PhosphorTone.ink,
                          boxShadow: [
                            BoxShadow(
                              color: PhosphorTone.accent.withValues(alpha: .8),
                              blurRadius: 10,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            if (!_color)
              const IgnorePointer(child: CustomPaint(painter: _Raster())),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.fromBorderSide(
                    BorderSide(color: PhosphorTone.line),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Raster extends CustomPainter {
  const _Raster();

  @override
  void paint(Canvas canvas, Size size) {
    final rows = Path();
    for (var y = 0.0; y < size.height; y += 2.5) {
      rows.addRect(Rect.fromLTWH(0, y + 1.5, size.width, 1));
    }
    canvas.drawPath(rows, Paint()..color = const Color(0x5A000000));
  }

  @override
  bool shouldRepaint(_Raster old) => false;
}
