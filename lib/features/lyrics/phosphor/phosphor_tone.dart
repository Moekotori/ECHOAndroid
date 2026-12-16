import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';

/// 「终端」样式的绿色荧光屏配色：P1 荧光粉的绿，亮处偏白，余辉偏暗绿。
///
/// 整页固定用这一套，不随应用深浅色和封面色变化。
abstract final class PhosphorTone {
  static const bg = Color(0xFF040905);

  /// 当前行与标题：荧光最亮处。
  static const ink = Color(0xFFD2FFDA);
  static const accent = Color(0xFF6CFF8F);

  /// 已唱过的行、次要信息。
  static const dim = Color(0xFF86C493);
  static const faint = Color(0xFF4B7A56);
  static const line = Color(0x3C6CFF8F);

  /// 文字辉光，只给当前行和少数强调处。
  static List<Shadow> glow([double strength = 1]) => [
    Shadow(
      color: accent.withValues(alpha: .55 * strength),
      blurRadius: 9 * strength,
    ),
  ];

  /// 显像管三色电子束没对齐时的红蓝镶边，叠在最亮的字上。
  static const fringe = [
    Shadow(color: Color(0x66FF3D71), offset: Offset(-1, 0), blurRadius: 1),
    Shadow(color: Color(0x6633D6FF), offset: Offset(1, 0), blurRadius: 1),
  ];

  /// 最亮的字：辉光加镶边。
  static List<Shadow> hot([double strength = 1]) => [
    ...glow(strength),
    ...fringe,
  ];

  /// 队列、信号路径等应用自己的面板打开时读到的色板。
  static const colors = EchoColors(
    brightness: Brightness.dark,
    bg: bg,
    surface: Color(0xFF0E1A11),
    surfaceHigh: Color(0xFF17291B),
    fg: ink,
    fg2: dim,
    fg3: faint,
    line: line,
    hair: Color(0x556CFF8F),
    glass: Color(0xF00E1A11),
    glassLine: Color(0x556CFF8F),
    dockShadow: Color(0x66000000),
    accent: accent,
  );
}
