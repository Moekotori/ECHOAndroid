import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import 'backdrops/aurora_backdrop.dart';
import 'lyrics_backdrop.dart';
import 'lyrics_surface.dart';
import 'word_effect.dart';

/// 画一行歌词所需的状态。
@immutable
class LyricLineState {
  const LyricLineState({
    required this.text,
    required this.index,
    required this.offset,
    required this.fontSize,
    required this.surface,
    this.start,
    this.sweep,
    this.effect = WordEffect.flow,
    this.holds = const {},
    this.highlighted,
    this.singleLine = false,
  });

  final String text;
  final int index;
  final Duration? start;

  /// 与当前行的距离：当前行为 0，上方为负，下方为正。
  final int offset;

  /// 「设置 → 歌词 → 字号」。
  final double fontSize;

  /// 当前背景给出的颜色。
  final LyricsSurface surface;

  /// 当前行带逐字时间时，已唱到第几个字符（见 `LyricLine.sungChars`），逐帧变化；
  /// 其余行为 null。交给 `LyricText` 绘制，样式通常不必直接读。
  final ValueListenable<double>? sweep;

  /// 「设置 → 歌词 → 逐字效果」。
  final WordEffect effect;

  /// 拖长的尾音所在的字符下标（UTF-16），这些字唱的时候另加光晕和轻微放大。
  final Set<int> holds;

  final bool? highlighted;
  final bool singleLine;
  bool get current => highlighted ?? offset == 0;
}

/// 整页样式给预览用的底色与文字颜色。
typedef LyricsPreviewTone = ({Color background, LyricsSurface surface});

/// 歌词样式：排版、每行外观、滚动锚点，以及自带的画面 [backdrop]。
///
/// 新增样式：继承本类，放进 `styles/`，再登记到 `LyricsAppearance.styles`。
abstract class LyricsStyle {
  const LyricsStyle();

  /// 显示名，也是存进设置的值，改名需迁移设置。
  String get name;

  /// 选项里的补充说明。
  String? get description => null;

  /// 播放页背后的画面与它给出的颜色。默认是从封面取色的流光。
  LyricsBackdrop get backdrop => const AuroraBackdrop();

  /// 封面页的专辑封面下方是否显示一行当前歌词，点它翻到歌词页。
  bool get lineOnCover => false;

  /// 样式接管整个播放页（封面与歌词合成一页，自带控件），例如 Terminal Code、消息。
  /// 为 true 时播放页不再翻页，改由样式对应的整页播放器绘制（见 `PlayerPage`）。
  bool get ownsPlayer => false;

  /// 特殊样式：画面由内置引擎另行生成、带独立设置（例如 Afterglow），样式页在名字旁标出。
  bool get special => false;

  /// 整页样式自带的配色。样式页和逐字高亮页的预览用它铺底、给字上色，
  /// 返回 null 时用 [backdrop]。
  LyricsPreviewTone? previewTone(EchoColors colors, double hue) => null;

  /// 短句的最小行高。长句按排版后的高度扩展。
  double rowExtent(double fontSize) => (fontSize * 2.4).roundToDouble();

  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(fontSize: fontSize);

  double lineHorizontalInset(double fontSize, {required bool current}) => 0;

  double get lineVerticalInset => 0;

  /// 翻译、注音行的对齐，跟随本样式歌词行的对齐。
  TextAlign get alternateAlign => TextAlign.start;

  /// 翻译、注音的字号与行高，颜色由视图按背景给出。
  TextStyle alternateTextStyle(double fontSize) {
    final primary = lineTextStyle(fontSize, current: true);
    return TextStyle(
      fontSize: fontSize * .55,
      height: 1.3,
      fontFamily: primary.fontFamily,
      fontFamilyFallback: primary.fontFamilyFallback,
    );
  }

  /// 翻译、注音与本行原文同进退：默认随远近变淡，免得远处的译文比原文还清楚。
  /// 样式给原文加了虚化、缩放时应覆盖，一并作用到 [alternates]。
  Widget buildAlternates(
    BuildContext context,
    LyricLineState line,
    Widget alternates,
  ) => AnimatedOpacity(
    opacity: line.current
        ? 1
        : switch (line.offset.abs()) {
            1 => .8,
            2 => .6,
            3 => .45,
            _ => .35,
          },
    duration: Motion.of(context, Motion.fast),
    child: alternates,
  );

  TextStyle? get lineCaptionStyle => null;

  /// 当前行停在视口高度的哪个比例处。
  double get anchor => .4;

  EdgeInsets get padding => const EdgeInsets.symmetric(horizontal: 28);

  /// 纯文本歌词保持自然换行，复用样式的正文字体。
  String? get plainTextFont => null;

  /// 视口上下边缘的渐隐遮罩，返回 null 不加。
  Gradient? get edgeFade => const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x00000000),
      Color(0xFF000000),
      Color(0xFF000000),
      Color(0x00000000),
    ],
    stops: [0, .14, .82, 1],
  );

  /// 画一行。外层已处理点按跳转和行高，这里只管文字外观。
  /// 文字用 `LyricText`，逐字高亮随之生效。
  Widget buildLine(BuildContext context, LyricLineState line);
}
