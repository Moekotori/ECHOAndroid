import 'package:material_ui/material_ui.dart';

import '../features/lyrics/lyric_line.dart';

/// 样例歌词：自拟文字，用来看排版、滚动节奏和逐字高亮。
///
/// 除括号里的前奏、间奏外，每行按字拆成逐字时间，见 [_byChar]。
final sampleLyrics = [for (final l in _lines) _byChar(l, _lines)];

/// 把一行拆成逐字时间：每字 0.32–0.5 秒长短不一，最后一个字是约 1.15 秒的尾音；
/// 总长超过到下一行间隔的八成时等比压缩。之后留白，能看到整行唱完后的状态。
LyricLine _byChar(LyricLine line, List<LyricLine> all) {
  if (line.text.startsWith('（')) return line;
  final i = all.indexOf(line);
  final next = i + 1 < all.length
      ? all[i + 1].at
      : line.at + const Duration(seconds: 6);
  final chars = line.text.characters.toList();
  final ms = [
    for (var j = 0; j < chars.length; j++)
      j == chars.length - 1 ? 1150 : 320 + (j * 37 + i * 13) % 5 * 45,
  ];
  final total = ms.fold(0, (a, b) => a + b);
  final budget = (next - line.at).inMilliseconds * .8;
  final k = total > budget ? budget / total : 1.0;
  var at = line.at;
  return LyricLine.timed(line.at, [
    for (var j = 0; j < chars.length; j++)
      LyricWord(
        at,
        chars[j],
        end: at += Duration(milliseconds: (ms[j] * k).round()),
      ),
  ]);
}

const _lines = <LyricLine>[
  LyricLine(Duration(seconds: 0), '（前奏）'),
  LyricLine(Duration(seconds: 18), '傍晚的风吹过站台'),
  LyricLine(Duration(seconds: 26), '列车还没有来'),
  LyricLine(Duration(seconds: 34), '你把围巾绕了两圈'),
  LyricLine(Duration(seconds: 42), '说今年冬天会很短'),
  LyricLine(Duration(seconds: 52), '路灯一盏一盏亮起'),
  LyricLine(Duration(seconds: 60), '照着回家的方向'),
  LyricLine(Duration(seconds: 68), '我数着窗外的树影'),
  LyricLine(Duration(seconds: 76), '一棵一棵往后退'),
  LyricLine(Duration(seconds: 88), '如果明天下雨'),
  LyricLine(Duration(seconds: 95), '就在屋檐下多等一会'),
  LyricLine(Duration(seconds: 103), '如果明天放晴'),
  LyricLine(Duration(seconds: 110), '就去河边走一走'),
  LyricLine(Duration(seconds: 122), '（间奏）'),
  LyricLine(Duration(seconds: 140), '旧收音机还在唱'),
  LyricLine(Duration(seconds: 148), '那首没有名字的歌'),
  LyricLine(Duration(seconds: 156), '你轻轻跟着哼'),
  LyricLine(Duration(seconds: 164), '好像什么都没变过'),
  LyricLine(Duration(seconds: 176), '如果明天下雨'),
  LyricLine(Duration(seconds: 183), '就在屋檐下多等一会'),
  LyricLine(Duration(seconds: 191), '如果明天放晴'),
  LyricLine(Duration(seconds: 198), '就去河边走一走'),
  LyricLine(Duration(seconds: 212), '列车终于进站'),
  LyricLine(Duration(seconds: 220), '我们没有说再见'),
  LyricLine(Duration(seconds: 232), '风还在吹'),
  LyricLine(Duration(seconds: 240), '冬天很短'),
  LyricLine(Duration(seconds: 256), '（尾奏）'),
];
