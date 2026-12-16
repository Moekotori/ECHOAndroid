import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/theme_decor.dart';

/// 缩小的应用首页：页头、封面、两行列表和底部悬浮坞。
/// 给了 [split] 时右下半边换成这套色板，表示跟随系统。
class ThemeMiniScreen extends CustomPainter {
  const ThemeMiniScreen({required this.hue, required this.palette, this.split});

  final double hue;
  final EchoColors palette;
  final EchoColors? split;

  @override
  void paint(Canvas canvas, Size size) {
    _paintScreen(canvas, size, palette);
    final other = split;
    if (other == null) return;
    canvas.save();
    canvas.clipPath(
      Path()
        ..moveTo(size.width, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
    );
    _paintScreen(canvas, size, other);
    canvas.restore();
  }

  void _paintScreen(Canvas canvas, Size size, EchoColors p) {
    final w = size.width, h = size.height;
    // 带强调色的配色（主题预设、插件）封面跟强调色走，和真实界面一致。
    // 白、灰这类无彩强调色没有色相，仍用封面色。
    final accent = p.accent == null ? null : HSLColor.fromColor(p.accent!);
    final hue = accent == null || accent.saturation < .15
        ? this.hue
        : accent.hue;
    final wash = p.wash;
    if (wash != null) {
      wash.paint(canvas, Offset.zero & size);
    } else {
      canvas.drawRect(Offset.zero & size, Paint()..color = p.bg);
    }
    final decor = p.decor;
    void bar(double x, double y, double width, double height, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x * w, y * h, width * w, height),
          Radius.circular(height / 2),
        ),
        Paint()..color = color,
      );
    }

    // 页头标题
    bar(.1, .08, .42, h * .035, p.fg.withValues(alpha: .85));
    // 封面
    final cover = Rect.fromLTWH(w * .1, h * .16, w * .8, h * .34);
    canvas.drawRRect(
      RRect.fromRectAndRadius(cover, Radius.circular(w * .07)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          // 专属主题的封面用它的进度双色，一眼看出主题的个性。
          colors: decor != null
              ? [decor.progress.$1, decor.progress.$2]
              : [
                  HSLColor.fromAHSL(
                    1,
                    hue % 360,
                    .55,
                    p.isDark ? .5 : .66,
                  ).toColor(),
                  HSLColor.fromAHSL(
                    1,
                    (hue + 48) % 360,
                    .5,
                    p.isDark ? .3 : .48,
                  ).toColor(),
                ],
        ).createShader(cover),
    );
    bar(.1, .54, .5, h * .028, p.fg.withValues(alpha: .8));
    bar(.1, .59, .32, h * .022, p.fg2.withValues(alpha: .6));
    // 两行列表
    for (var i = 0; i < 2; i++) {
      final y = .66 + i * .085;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * .1, h * y, h * .06, h * .06),
          Radius.circular(w * .025),
        ),
        Paint()..color = p.surfaceHigh,
      );
      bar(
        .1 + h * .08 / w,
        y + .008,
        .44,
        h * .02,
        p.fg.withValues(alpha: .55),
      );
      bar(
        .1 + h * .08 / w,
        y + .036,
        .28,
        h * .016,
        p.fg3.withValues(alpha: .6),
      );
    }
    // 悬浮坞
    final dock = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .08, h * .86, w * .84, h * .09),
      Radius.circular(h * .045),
    );
    canvas.drawRRect(
      dock.shift(Offset(0, h * .008)),
      Paint()
        ..color = p.dockShadow.withValues(alpha: p.dockShadow.a * .5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawRRect(dock, Paint()..color = p.isDark ? p.surfaceHigh : p.bg);
    canvas.drawRRect(
      dock,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = p.hair,
    );
    canvas.drawCircle(
      Offset(w * .17, h * .905),
      h * .022,
      Paint()..color = p.fg.withValues(alpha: .7),
    );
    bar(.25, .895, .3, h * .02, p.fg.withValues(alpha: .45));
    if (decor != null) {
      paintThemeMark(
        canvas,
        decor.shape,
        decor.mark,
        center: w * .78,
        bottom: h * .905 + w * .02,
        scale: w / 22 * .16,
      );
    }
  }

  @override
  bool shouldRepaint(ThemeMiniScreen old) =>
      old.hue != hue || old.palette != palette || old.split != split;
}
