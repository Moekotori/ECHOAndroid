import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../lyric_line.dart';

/// 下一句开始前这么久，歌手就开始「输入」（显示三个跳动的点）。
const chatTypingLead = Duration(milliseconds: 1500);

/// 相邻两句相隔这么久以上就另起一组，组前标出时间。
const chatGroupGap = Duration(seconds: 10);

/// 前奏、间奏一类不发成消息的行：空行，或整行包在括号里，例如「（间奏）」「(Instrumental)」。
bool isChatBreak(LyricLine line) {
  final t = line.text.trim();
  if (t.isEmpty) return true;
  return !line.background && _bracketed.hasMatch(t);
}

final _bracketed = RegExp(r'^[（(\[【].*[）)\]】]$');

/// 消息列表此刻的形状。只在形状变化时通知，列表不随逐帧时钟重建。
@immutable
class ChatShape {
  const ChatShape({required this.last, this.pending});

  /// 已经开始的最后一行（可能是间奏行），-1 表示第一行还没开始。
  final int last;

  /// 正在「输入」的下一句，显示为三个跳动的点。
  final int? pending;

  static const empty = ChatShape(last: -1);

  @override
  bool operator ==(Object other) =>
      other is ChatShape && other.last == last && other.pending == pending;

  @override
  int get hashCode => Object.hash(last, pending);
}

/// 按播放位置推出消息列表的形状。
///
/// [index] 是 `LyricsClock` 给出的当前行，[sung] 是这一行已「打」出的字符数（见 [chatSungAt]）。
/// 第一行开始前和间奏中，下一句一直在「输入」；一句唱完、离下一句不到 [chatTypingLead] 时也是。
ChatShape chatShapeAt(
  List<LyricLine> lines,
  int index,
  Duration now,
  double sung,
) {
  if (lines.isEmpty) return ChatShape.empty;
  final i = index.clamp(0, lines.length - 1);
  final last = now >= lines[i].at ? i : i - 1;
  int? next(int from) {
    for (var k = math.max(0, from); k < lines.length; k++) {
      if (!isChatBreak(lines[k])) return k;
    }
    return null;
  }

  final upcoming = next(last + 1);
  if (last < 0) return ChatShape(last: -1, pending: upcoming);
  if (upcoming == null) return ChatShape(last: last);
  final current = lines[last];
  if (isChatBreak(current)) return ChatShape(last: last, pending: upcoming);
  final done = sung >= current.text.length;
  final soon = lines[upcoming].at - now <= chatTypingLead;
  return ChatShape(last: last, pending: done && soon ? upcoming : null);
}

/// 第 [line] 句在 [now] 时已经「打」出几个字符（UTF-16，可带小数）。
///
/// 有逐字时间时按演唱进度；只有行时间时按固定节奏打字：每字约 85 ms，
/// 最多用掉到下一句 [lineEnd] 间隔的六成，让整句在开唱后很快出完。
double chatSungAt(LyricLine line, Duration now, {Duration? lineEnd}) {
  if (now < line.at) return 0;
  if (line.hasWords) return line.sungChars(now, lineEnd: lineEnd);
  final length = line.text.length;
  if (length == 0) return 0;
  final gap = lineEnd == null ? const Duration(seconds: 4) : lineEnd - line.at;
  final budget = math.min(length * 85, gap.inMilliseconds * .6);
  if (budget <= 0) return length.toDouble();
  final t = (now - line.at).inMilliseconds / budget;
  return length * t.clamp(0.0, 1.0);
}
