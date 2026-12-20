import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'page_surface.dart';

/// 饱和度 ×1.5（Rec.709 亮度权重）。
const _saturate = <double>[
  1.3937, -.3576, -.0361, 0, 0, //
  -.1063, 1.1424, -.0361, 0, 0, //
  -.1063, -.3576, 1.4639, 0, 0, //
  0, 0, 0, 1, 0, //
];

/// 毛玻璃的底：模糊并略提饱和度背后的内容。
ui.ImageFilter _frost(double sigma) => ui.ImageFilter.compose(
  outer: const ui.ColorFilter.matrix(_saturate),
  inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
);

/// 仅供互不重叠的胶囊共享背景。浮在磨砂卡片上的提示和跳转键仍独立采样。
class GlassSurfaceGroup extends InheritedWidget {
  const GlassSurfaceGroup({
    super.key,
    required this.backdropKey,
    required super.child,
  });

  final BackdropKey backdropKey;

  @override
  bool updateShouldNotify(GlassSurfaceGroup oldWidget) =>
      oldWidget.backdropKey != backdropKey;
}

/// 玻璃胶囊（底栏、迷你条、提示）：模糊背后的内容，再盖一层半透明底色。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    required this.radius,
    this.color,
  });

  final Widget child;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: c.dockShadow,
            blurRadius: 34,
            spreadRadius: -14,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          backdropGroupKey: context
              .dependOnInheritedWidgetOfExactType<GlassSurfaceGroup>()
              ?.backdropKey,
          filter: _frost(24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color ?? c.glass,
              borderRadius: shape,
              border: Border.all(color: c.glassLine),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 内容层的卡片面：设置分组、首页卡片、面板、弹层、搜索框等。
///
/// 平时是纯色圆角面。处在自定义背景（[PageBackdrop]）里时换成磨砂面：模糊背后的
/// 壁纸，盖一层半透明的卡片色，描一圈细亮边，让壁纸的颜色透进来而文字仍然清楚。
/// 只有和页面底色明暗相近的不透明底色才磨砂；深色实心按钮、半透明底保持原样。
/// [clip] 为真时纯色面也按圆角裁切内容。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.radius,
    this.color,
    this.glassColor,
    this.padding,
    this.margin,
    this.border,
    this.clip = false,
    this.solid = false,
    this.width,
    this.height,
    this.alignment,
    this.child,
  });

  final double radius;
  final double? width, height;
  final AlignmentGeometry? alignment;

  /// 底色，默认 [EchoColors.surface]。
  final Color? color;

  /// 磨砂面的着色；不给时用 [color]。按钮这类透明底需要磨砂时单独指定。
  final Color? glassColor;
  final EdgeInsetsGeometry? padding, margin;
  final BoxBorder? border;
  final bool clip;

  /// 为真时不磨砂、不铺壁纸渐变，例如实心的主按钮。
  final bool solid;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final fill = color ?? c.surface;
    final shape = BorderRadius.circular(radius);
    Widget inner = child ?? const SizedBox();
    if (alignment case final alignment?) {
      inner = Align(alignment: alignment, child: inner);
    }
    if (padding case final padding?) {
      inner = Padding(padding: padding, child: inner);
    }
    // 自定义背景范围内，卡片按壁纸的点缀色铺一层淡淡的斜向渐变。
    final backdrop = solid ? null : PageBackdrop.of(context);
    if (backdrop != null &&
        backdrop.cardTint > 0 &&
        backdrop.accents.length >= 2) {
      final a = backdrop.cardTint * (c.isDark ? .30 : .24);
      inner = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              backdrop.accents.first.withValues(alpha: a),
              backdrop.accents.last.withValues(alpha: a * .55),
            ],
          ),
        ),
        child: inner,
      );
    }
    final tint = glassColor ?? fill;
    final Widget surface = backdrop != null && _frostable(tint, c)
        ? ClipRRect(
            borderRadius: shape,
            child: BackdropFilter.grouped(
              filter: _frost(20),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: c.isDark ? .5 : .56),
                  borderRadius: shape,
                  border:
                      border ??
                      Border.all(
                        color: const Color(
                          0xFFFFFFFF,
                        ).withValues(alpha: c.isDark ? .08 : .5),
                        width: .8,
                      ),
                ),
                child: inner,
              ),
            ),
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: shape,
              border: border,
            ),
            child: clip ? ClipRRect(borderRadius: shape, child: inner) : inner,
          );
    Widget out = width == null && height == null
        ? surface
        : SizedBox(width: width, height: height, child: surface);
    if (margin case final margin?) out = Padding(padding: margin, child: out);
    return out;
  }
}

/// 和页面底色明暗相近的不透明底色才换成磨砂面。
bool _frostable(Color fill, EchoColors c) {
  if (fill.a < .99) return false;
  double luma(Color x) => .2126 * x.r + .7152 * x.g + .0722 * x.b;
  return (luma(fill) - luma(c.bg)).abs() < .25;
}
