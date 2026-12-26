import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'background_render.dart';

/// 打开取景页，让用户在整张图上框出页面背景显示的范围。
///
/// 框的比例与屏幕一致；返回按原图归一化的范围，取消时为 null。
Future<Rect?> showBackgroundCrop(
  BuildContext context,
  ui.Image image, {
  Rect? initial,
}) => Navigator.of(context, rootNavigator: true).push<Rect>(
  PageRouteBuilder<Rect>(
    transitionDuration: Motion.of(context, Motion.slow),
    reverseTransitionDuration: Motion.of(context, Motion.medium),
    pageBuilder: (_, _, _) =>
        BackgroundCropPage(image: image, initial: initial),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      child: child,
    ),
  ),
);

/// 让 [crop] 的像素比例等于 [aspect]，保持中心并尽量不出原图。
Rect fitCrop(Rect crop, Size image, double aspect) {
  final center = Offset(
    crop.center.dx * image.width,
    crop.center.dy * image.height,
  );
  var w = crop.width * image.width, h = crop.height * image.height;
  if (w / h > aspect) {
    w = h * aspect;
  } else {
    h = w / aspect;
  }
  final shrink = math.min(1.0, math.min(image.width / w, image.height / h));
  w *= shrink;
  h *= shrink;
  final left = (center.dx - w / 2).clamp(0.0, image.width - w);
  final top = (center.dy - h / 2).clamp(0.0, image.height - h);
  return Rect.fromLTWH(
    left / image.width,
    top / image.height,
    w / image.width,
    h / image.height,
  );
}

class BackgroundCropPage extends StatefulWidget {
  const BackgroundCropPage({super.key, required this.image, this.initial});
  final ui.Image image;
  final Rect? initial;

  @override
  State<BackgroundCropPage> createState() => _BackgroundCropPageState();
}

class _BackgroundCropPageState extends State<BackgroundCropPage> {
  Rect? _crop;
  Rect _startCrop = Rect.zero;
  Offset _startFocal = Offset.zero;
  Size _frame = Size.zero;
  bool _moving = false;

  Size get _image =>
      Size(widget.image.width.toDouble(), widget.image.height.toDouble());

  double _aspect(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.isEmpty ? 9 / 19.5 : size.width / size.height;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final aspect = _aspect(context);
    _crop = switch (widget.initial ?? _crop) {
      final crop? => fitCrop(
        normalizeCrop(crop, _image, aspect),
        _image,
        aspect,
      ),
      null => coverCrop(_image, aspect),
    };
  }

  /// 原图像素 / 框内逻辑像素。越大看到的范围越多。
  double get _density => _crop!.width * _image.width / _frame.width;

  void _start(ScaleStartDetails d) {
    _startCrop = _crop!;
    _startFocal = d.localFocalPoint;
    setState(() => _moving = true);
  }

  void _update(ScaleUpdateDetails d) {
    final image = _image;
    final k0 = _startCrop.width * image.width / _frame.width;
    final most = math.min(
      image.width / _frame.width,
      image.height / _frame.height,
    );
    final k = (k0 / d.scale).clamp(most / 8, most);
    final anchor = Offset(
      _startCrop.left * image.width + _startFocal.dx * k0,
      _startCrop.top * image.height + _startFocal.dy * k0,
    );
    final topLeft = anchor - d.localFocalPoint * k;
    final w = _frame.width * k / image.width;
    final h = _frame.height * k / image.height;
    setState(() {
      _crop = Rect.fromLTWH(
        (topLeft.dx / image.width).clamp(0.0, 1 - w),
        (topLeft.dy / image.height).clamp(0.0, 1 - h),
        w,
        h,
      );
    });
  }

  void _reset() {
    EchoHaptics.selectionClick(context);
    setState(() => _crop = coverCrop(_image, _aspect(context)));
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final aspect = _aspect(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: c.bg,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
                child: Text(
                  l10n.backgroundCropHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 18 / 13, color: c.fg2),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final room = Size(box.maxWidth - 64, box.maxHeight - 24);
                    final frame = room.width / room.height > aspect
                        ? Size(room.height * aspect, room.height)
                        : Size(room.width, room.width / aspect);
                    _frame = frame;
                    final at = Offset(
                      (box.maxWidth - frame.width) / 2,
                      (box.maxHeight - frame.height) / 2,
                    );
                    final k = _density;
                    final crop = _crop!;
                    final shown = Rect.fromLTWH(
                      at.dx - crop.left * _image.width / k,
                      at.dy - crop.top * _image.height / k,
                      _image.width / k,
                      _image.height / k,
                    );
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: _start,
                      onScaleUpdate: _update,
                      onScaleEnd: (_) => setState(() => _moving = false),
                      onDoubleTap: _reset,
                      child: ClipRect(
                        child: Stack(
                          children: [
                            Positioned.fromRect(
                              rect: shown,
                              child: RawImage(
                                image: widget.image,
                                fit: BoxFit.fill,
                                filterQuality: FilterQuality.medium,
                              ),
                            ),
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _FramePainter(
                                  frame: at & frame,
                                  shade: c.bg.withValues(alpha: .78),
                                  line: c.fg.withValues(alpha: .9),
                                  guide: c.fg.withValues(alpha: .28),
                                  guides: _moving,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Row(
                  children: [
                    _TextAction(
                      label: l10n.cancel,
                      color: c.fg2,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const Spacer(),
                    _TextAction(label: l10n.reset, color: c.fg2, onTap: _reset),
                    _TextAction(
                      label: l10n.done,
                      color: c.fg,
                      bold: true,
                      onTap: () => Navigator.of(context).pop(_crop),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.color,
    required this.onTap,
    this.bold = false,
  });
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool bold;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .94,
    onTap: onTap,
    semanticLabel: label,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 16,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          color: color,
        ),
      ),
    ),
  );
}

/// 框外压暗，框线一像素；拖动时显示三分线帮助构图。
class _FramePainter extends CustomPainter {
  _FramePainter({
    required this.frame,
    required this.shade,
    required this.line,
    required this.guide,
    required this.guides,
  });

  final Rect frame;
  final Color shade, line, guide;
  final bool guides;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Path()..addRect(Offset.zero & size);
    final hole = RRect.fromRectAndRadius(frame, const Radius.circular(18));
    canvas.drawPath(
      Path.combine(PathOperation.difference, outer, Path()..addRRect(hole)),
      Paint()..color = shade,
    );
    if (guides) {
      final p = Paint()
        ..color = guide
        ..strokeWidth = 1;
      for (var i = 1; i < 3; i++) {
        final x = frame.left + frame.width * i / 3;
        final y = frame.top + frame.height * i / 3;
        canvas.drawLine(Offset(x, frame.top), Offset(x, frame.bottom), p);
        canvas.drawLine(Offset(frame.left, y), Offset(frame.right, y), p);
      }
    }
    canvas.drawRRect(
      hole,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.frame != frame ||
      old.shade != shade ||
      old.line != line ||
      old.guide != guide ||
      old.guides != guides;
}
