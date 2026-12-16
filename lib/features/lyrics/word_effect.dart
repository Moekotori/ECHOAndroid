/// 逐字高亮的效果，存进「设置 → 歌词 → 逐字效果」的是 [name]。
///
/// 各效果共用一套按字绘制：每个字有自己的进度，拖长的尾音另有光晕和轻微放大。
enum WordEffect {
  /// 柔光：宽柔边从左往右扫过，唱过的字微微抬起。
  flow,

  /// 未唱的字虚焦，唱到时凝成清晰并浮到原位。
  ink,

  /// 同「柔光」，但唱过的字染上由强调色展开的渐变。
  aurora,

  /// 浮现：未唱的字在基线下方淡淡等着，唱到时淡入并落到原位。
  rise,

  /// 聚光：正在唱的字最亮并带强调色光晕，唱过的字回落到中等亮度。
  spotlight,

  /// 引线：柔光扫过的同时，字下一道强调色细线跟着唱到的位置走。
  tracer;

  static const key = 'wordEffect';

  static WordEffect parse(String? name) =>
      values.firstWhere((e) => e.name == name, orElse: () => flow);
}
