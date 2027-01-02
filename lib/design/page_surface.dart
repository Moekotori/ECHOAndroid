import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'theme_decor.dart';

/// 自定义背景此刻的画面：已按取景、模糊、亮度和饱和度处理好的整屏位图，
/// 再加一层页面底色遮罩，让文字在任意图片上都可读。
@immutable
class PageBackdropData {
  const PageBackdropData({
    required this.image,
    required this.veil,
    required this.luma,
    this.accents = const [],
    this.cardTint = 0,
  });
  final ui.Image image;

  /// 从背景取的两种点缀色（上、下），卡片按 [cardTint] 做淡渐变；空表示不渐变。
  final List<Color> accents;

  /// 卡片渐变强度 0–1。
  final double cardTint;

  /// 用户选的遮罩强度 0–1，叠加在可读性下限之上。
  final double veil;

  /// 位图的平均亮度（sRGB 编码值按 Rec.709 加权，0–1）。
  final double luma;

  /// 实际遮罩不透明度。图片和主题底色反差越大，先自动压到次要文字仍可读，
  /// 再按 [veil] 在剩余范围里调：深色主题配亮图、浅色主题配暗图都不会糊成一片。
  double veilFor(EchoColors c) {
    final bg = _luma(c.bg);
    final floor = c.isDark
        ? (luma <= .3 ? 0.0 : (luma - .3) / (luma - bg))
        : (luma >= .74 ? 0.0 : (.74 - luma) / (bg - luma));
    final base = floor.clamp(0.0, .85);
    return base + (1 - base) * veil.clamp(0.0, 1.0);
  }

  static double _luma(Color c) => .2126 * c.r + .7152 * c.g + .0722 * c.b;

  @override
  bool operator ==(Object other) =>
      other is PageBackdropData &&
      other.image == image &&
      other.veil == veil &&
      other.luma == luma &&
      listEquals(other.accents, accents) &&
      other.cardTint == cardTint;

  @override
  int get hashCode =>
      Object.hash(image, veil, luma, Object.hashAll(accents), cardTint);
}

/// 给一棵子树（通常是一个标签页）指定页面背景；[data] 为 null 时页面用纯色底。
class PageBackdrop extends InheritedWidget {
  const PageBackdrop({super.key, required this.data, required super.child});

  final PageBackdropData? data;

  static PageBackdropData? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageBackdrop>()?.data;

  @override
  bool updateShouldNotify(PageBackdrop old) => old.data != data;
}

/// 页面的底：平时是 [EchoColors.bg]，处在 [PageBackdrop] 里时换成背景图加遮罩，
/// 并让其中的 [Scaffold] 透明。
///
/// 同一路由里只画最外层一张，页面自己再包一层不会叠出双倍遮罩；
/// 推入的新路由各画一张，转场时上下两页互不透出。
class PageSurface extends StatelessWidget {
  const PageSurface({super.key, required this.child}) : _plain = true;

  /// 页面转场外层用：没有背景时什么都不画，保持原来的页面不变。
  const PageSurface._route({required this.child}) : _plain = false;

  final Widget child;
  final bool _plain;

  static final _clearThemes = Expando<ThemeData>('clearScaffold');

  /// 同一个主题只派生一次，避免每次重建都让下面的主题依赖失效。
  static ThemeData _clear(ThemeData base) => _clearThemes[base] ??= base
      .copyWith(scaffoldBackgroundColor: const Color(0x00000000));

  @override
  Widget build(BuildContext context) {
    final data = PageBackdrop.of(context);
    final route = ModalRoute.of(context);
    final mark = context.dependOnInheritedWidgetOfExactType<_Painted>();
    // 同一路由外层已经画过底，这一层只透传。
    final covered = mark != null && mark.route == route && mark.painted;
    final c = EchoColors.of(context);
    final wash = c.wash;
    final Widget? layer = covered
        ? null
        : data != null
        ? _BackdropLayer(data: data)
        : wash != null
        ? CustomPaint(painter: _WashPainter(wash))
        : (_plain ? CustomPaint(painter: _FlatPainter(c.bg)) : null);
    final theme = Theme.of(context);
    final scroll = ScrollConfiguration.of(context);
    final Widget group = BackdropGroup(child: child);
    // Android Material 3 的 StretchingOverscrollIndicator 在到顶/到底拉扯时会包一层
    // ImageFiltered(shader) 离屏层，导致内部 BackdropFilter（GlassCard / FrostedBar）
    // 无法采样下层背景而瞬间失去模糊。改用无离屏隔离的回弹滚动，保持毛玻璃连续稳定。
    final Widget content =
        Theme.of(context).platform == TargetPlatform.android
        ? ScrollConfiguration(
            behavior: scroll.copyWith(
              overscroll: false,
              physics: const BouncingScrollPhysics(),
            ),
            child: group,
          )
        : group;
    // 不论有没有背景图、底纹，外层画没画，页面都挂在同一个带键的位置上：
    // 开关背景、切换主题只换底下那一层，页面状态（滚动位置等）保留。
    return Stack(
      fit: StackFit.passthrough,
      children: [
        if (layer != null) Positioned.fill(child: layer),
        KeyedSubtree(
          key: const ValueKey('page'),
          child: Theme(
            data: data != null || wash != null ? _clear(theme) : theme,
            child: _Painted(
              route: route,
              painted: covered || layer != null,
              // 页面里的磨砂卡片共用一次背景读取（GlassCard 用 BackdropFilter.grouped）。
              child: content,
            ),
          ),
        ),
      ],
    );
  }
}

class _FlatPainter extends CustomPainter {
  const _FlatPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawRect(Offset.zero & size, Paint()..color = color);

  @override
  bool shouldRepaint(_FlatPainter old) => old.color != color;
}

class _WashPainter extends CustomPainter {
  const _WashPainter(this.wash);
  final ThemeWash wash;

  @override
  void paint(Canvas canvas, Size size) =>
      wash.paint(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(_WashPainter old) => old.wash != wash;
}

class _BackdropLayer extends StatelessWidget {
  const _BackdropLayer({required this.data});
  final PageBackdropData data;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ColoredBox(
      color: c.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: RawImage(
              image: data.image,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
          ColoredBox(color: c.bg.withValues(alpha: data.veilFor(c))),
        ],
      ),
    );
  }
}

class _Painted extends InheritedWidget {
  const _Painted({
    required this.route,
    required this.painted,
    required super.child,
  });
  final ModalRoute<Object?>? route;
  final bool painted;

  @override
  bool updateShouldNotify(_Painted old) =>
      old.route != route || old.painted != painted;
}

/// 在原有页面转场外面包一层 [PageSurface]，让 `MaterialPageRoute` 推入的
/// 页面（多用 [Scaffold]）在背景范围内也画同一张背景。
class BackdropPageTransitions extends PageTransitionsTheme {
  const BackdropPageTransitions({super.builders});

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => super.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    PageSurface._route(child: child),
  );
}
