import 'package:flutter/widgets.dart';

import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';

/// 上屏对没有时间轴的静态歌词怎么办。上屏自己不收输入，翻页来自下屏
/// （[DuoUpperLink]），两种样式两种做法。
enum DuoStaticMode {
  /// 整页文本列表：下屏每翻一页，列表滚动约一屏（找得到的那只主
  /// Scrollable）。
  list,

  /// 单句 / 几句的歌词屏（歌词台、车厢屏）：给静态歌词套一条合成时间轴
  /// （每行一秒），下屏每翻一页把「当前行」推进几行。
  line,
}

/// 一种整页样式在上屏的无控件拼装说明。
class DuoSkinSpec {
  const DuoSkinSpec({
    required this.mode,
    required this.build,
    this.step = 1,
    this.topOnFirstFrame = false,
  });

  final DuoStaticMode mode;

  /// [DuoStaticMode.line] 每页推进的行数。
  final int step;

  /// [DuoStaticMode.list]：作者的列表对静态歌词把锚点停在末行
  /// （`LyricsView`），首帧后要先跳回顶部。
  final bool topOnFirstFrame;

  /// 只用观赏组件拼出的整页；[lines] 与 [clock] 已按静态模式处理过。
  final Widget Function(
    BuildContext context,
    Track track,
    List<LyricLine> lines,
    LyricsClock clock,
    bool loading,
  )
  build;
}
