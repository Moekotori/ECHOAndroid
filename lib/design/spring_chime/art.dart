import 'package:material_ui/material_ui.dart';

import '../colors.dart';

/// 原图来自 ECHO-GPUI 的 extensions/spring-chime 1.7.2。
String springAsset(String name) => 'assets/spring_chime/$name.webp';

class SpringArt extends StatelessWidget {
  const SpringArt(
    this.name, {
    super.key,
    this.night,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.decodeWidth,
  });

  final String name;
  final String? night;
  final double? width, height;
  final int? decodeWidth;
  final BoxFit fit;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final asset = night != null && EchoColors.of(context).isDark
        ? night!
        : name;
    return Image.asset(
      springAsset(asset),
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
      excludeFromSemantics: true,
      cacheWidth:
          decodeWidth ??
          (width == null
              ? null
              : (width! * MediaQuery.devicePixelRatioOf(context)).ceil()),
    );
  }
}

/// PC 页头的装饰在右端。窄屏裁去左侧空白，保留人物比例。
class SpringRule extends StatelessWidget {
  const SpringRule(this.asset, {super.key});
  final String asset;
  static const height = 48.0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: SpringArt(
      asset,
      height: height,
      fit: BoxFit.cover,
      alignment: Alignment.centerRight,
      decodeWidth: 1152,
    ),
  );
}
