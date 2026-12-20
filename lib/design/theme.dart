import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'page_surface.dart';

/// Android 用系统默认字族，避免 Material 指定 Roboto。iOS 保留平台自带的系统字体映射。
String? get systemFontFamily =>
    defaultTargetPlatform == TargetPlatform.android ? 'sans-serif' : null;

ThemeData echoTheme(Brightness brightness, {EchoColors? palette}) {
  final c =
      palette ??
      (brightness == Brightness.dark ? EchoColors.dark : EchoColors.light);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF5B6CFF),
        brightness: brightness,
      ).copyWith(
        surface: c.bg,
        onSurface: c.fg,
        primary: c.fg,
        onPrimary: c.bg,
        outline: c.hair,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    fontFamily: systemFontFamily,
    // 不要水波；按下时铺一层与 PressHighlight 相同的淡色，让 ListTile、菜单项也有按下反馈。
    splashFactory: NoSplash.splashFactory,
    highlightColor: c.fg.withValues(alpha: .06),
    extensions: [c],
    // 所有推入的页面统一从右侧滑入、可侧滑返回，与 CupertinoPageRoute 一致；
    // 自定义背景范围内，推入的页面也画背景图。
    pageTransitionsTheme: BackdropPageTransitions(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: const CupertinoPageTransitionsBuilder(),
      },
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
  );
}

/// 应用此刻装配的浅色、深色两套色板（含插件覆盖）。
///
/// 主题小样这类预览从这里取色，而不是直接读 [EchoColors.light]/[EchoColors.dark]，
/// 这样插件配色或以后新增的配色方案生效时，预览和真实界面一致。
class EchoPalettes extends InheritedWidget {
  const EchoPalettes({
    super.key,
    required this.light,
    required this.dark,
    required super.child,
  });

  final EchoColors light, dark;

  static EchoPalettes? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EchoPalettes>();

  static EchoColors lightOf(BuildContext context) =>
      maybeOf(context)?.light ?? EchoColors.light;

  static EchoColors darkOf(BuildContext context) =>
      maybeOf(context)?.dark ?? EchoColors.dark;

  @override
  bool updateShouldNotify(EchoPalettes old) =>
      old.light != light || old.dark != dark;
}
