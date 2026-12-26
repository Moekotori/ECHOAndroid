import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../design/echo_haptics.dart';
import '../../../design/motion.dart';
import '../../library/track.dart';
import '../lyric_line.dart';
import '../lyrics_clock.dart';
import '../terminal/terminal_tone.dart';
import 'phosphor_tone.dart';

/// `tail -f lyrics.lrc`：歌词像日志一样逐行追加到屏幕底部。
///
/// 还没唱到的行不显示；当前行随演唱逐字打出来（有逐字时间时跟着词，
/// 否则在行首按打字速度打完），光标停在行尾。唱过的行往上推，亮度像荧光粉
/// 余辉一样逐渐衰减。点任意一行跳回那一句。纯文本歌词改成 `cat`，可上下滚动。
class PhosphorTail extends StatefulWidget {
  const PhosphorTail({
    super.key,
    required this.lines,
    required this.clock,
    required this.frame,
    required this.loading,
    required this.moving,
    required this.translation,
    required this.pronunciation,
    required this.onSeek,
    this.em = 15,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;

  /// 播放时每帧通知（秒），当前行据此打字、光标据此闪烁。
  final ValueListenable<double> frame;
  final bool loading;

  /// 正在播放且允许动效：为 false 时当前行整行显示，光标常亮。
  final bool moving;
  final bool translation, pronunciation;
  final ValueChanged<Duration> onSeek;
  final double em;

  /// 最多保留的已唱行数，屏幕再高也够填满。
  static const history = 48;

  @override
  State<PhosphorTail> createState() => _PhosphorTailState();
}

class _PhosphorTailState extends State<PhosphorTail> {
  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_onLine);
  }

  @override
  void didUpdateWidget(PhosphorTail old) {
    super.didUpdateWidget(old);
    if (!identical(old.clock, widget.clock)) {
      old.clock.removeListener(_onLine);
      widget.clock.addListener(_onLine);
    }
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onLine);
    super.dispose();
  }

  void _onLine() => setState(() {});

  TextStyle get _body => terminalText(widget.em, PhosphorTone.dim);

  @override
  Widget build(BuildContext context) {
    final lines = widget.lines;
    if (lines.isEmpty) return _status(context);
    if (lines.first.at.isNegative) return _cat();
    final current = widget.clock.value.clamp(0, lines.length - 1);
    final from = math.max(0, current - PhosphorTail.history);
    final rows = <Widget>[
      if (from == 0) _Prompt(r'tail -f lyrics.lrc', em: widget.em),
      for (var i = from; i < current; i++)
        _PastLine(
          key: ValueKey(i),
          line: lines[i],
          age: current - i,
          em: widget.em,
          translation: widget.translation,
          pronunciation: widget.pronunciation,
          onTap: () => _seek(lines[i].at),
        ),
      _LiveLine(
        key: ValueKey(current),
        line: lines[current],
        end: widget.clock.endOf(current),
        clock: widget.clock,
        frame: widget.frame,
        moving: widget.moving,
        em: widget.em,
        translation: widget.translation,
        pronunciation: widget.pronunciation,
        onTap: () => _seek(lines[current].at),
      ),
    ];
    return _BottomLog(
      duration: Motion.of(context, const Duration(milliseconds: 280)),
      children: rows,
    );
  }

  void _seek(Duration at) {
    EchoHaptics.selectionClick(context);
    widget.onSeek(at);
  }

  /// 读取中或没有歌词。
  Widget _status(BuildContext context) => _BottomLog(
    duration: Duration.zero,
    children: [
      _Prompt(r'tail -f lyrics.lrc', em: widget.em),
      if (widget.loading)
        ValueListenableBuilder(
          valueListenable: widget.frame,
          builder: (context, t, _) => Text(
            '${_spin[(t * 10).floor() % _spin.length]} waiting for lyrics.lrc',
            style: _body,
          ),
        )
      else ...[
        Text(
          "tail: cannot open 'lyrics.lrc': No such file or directory",
          style: _body.copyWith(color: PhosphorTone.faint),
        ),
        _Prompt('', em: widget.em, cursor: true),
      ],
    ],
  );

  /// 只有文字没有时间：像 `cat` 一次打印全文，从顶端开始可滚动。
  Widget _cat() => ListView(
    padding: EdgeInsets.zero,
    children: [
      _Prompt('cat lyrics.txt', em: widget.em),
      for (final line in widget.lines)
        Padding(
          padding: EdgeInsets.only(bottom: widget.em * .3),
          child: Text(
            line.text.isEmpty ? ' ' : line.text,
            style: _body.copyWith(color: PhosphorTone.ink),
          ),
        ),
      _Prompt('', em: widget.em, cursor: true),
    ],
  );
}

const _spin = ['|', '/', '-', r'\'];

/// 底部对齐、超出部分从顶端裁掉的日志；内容变高时平滑上推，像终端滚屏。
class _BottomLog extends StatelessWidget {
  const _BottomLog({required this.duration, required this.children});

  final Duration duration;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: _clipped()),
      // 顶端被推出屏幕的行渐渐隐入黑底，而不是被一刀切掉。
      const Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: 36,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [PhosphorTone.bg, Color(0x00040905)],
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _clipped() => ClipRect(
    child: LayoutBuilder(
      builder: (context, box) => OverflowBox(
        alignment: Alignment.bottomLeft,
        minWidth: box.maxWidth,
        maxWidth: box.maxWidth,
        minHeight: 0,
        maxHeight: double.infinity,
        child: AnimatedSize(
          duration: duration,
          curve: Motion.emphasized,
          alignment: Alignment.topLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}

/// `$ 命令`；[cursor] 时在后面放一个常亮光标，表示等待输入。
class _Prompt extends StatelessWidget {
  const _Prompt(this.command, {required this.em, this.cursor = false});

  final String command;
  final double em;
  final bool cursor;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: em * .35),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: r'$ ',
            style: TextStyle(
              color: PhosphorTone.accent,
              shadows: PhosphorTone.glow(.6),
            ),
          ),
          TextSpan(text: command),
          if (cursor) WidgetSpan(child: _Cursor(em: em)),
        ],
      ),
      style: terminalText(em * .86, PhosphorTone.dim),
    ),
  );
}

/// 方块光标。
class _Cursor extends StatelessWidget {
  const _Cursor({required this.em, this.on = true});

  final double em;
  final bool on;

  @override
  Widget build(BuildContext context) => Container(
    width: em * .58,
    height: em * 1.18,
    margin: EdgeInsets.only(left: em * .08),
    decoration: on
        ? BoxDecoration(
            color: PhosphorTone.accent,
            boxShadow: [
              BoxShadow(
                color: PhosphorTone.accent.withValues(alpha: .5),
                blurRadius: 8,
              ),
            ],
          )
        : null,
  );
}

/// 一行 `[mm:ss] 正文`，时间戳挂在左边，正文折行时对齐正文。
class _Row extends StatelessWidget {
  const _Row({
    required this.at,
    required this.em,
    required this.stamp,
    required this.child,
    this.companions = const [],
    this.onTap,
  });

  final Duration at;
  final double em;
  final Color stamp;
  final Widget child;
  final List<Widget> companions;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: em * .22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: em * 4.2,
            child: Padding(
              padding: EdgeInsets.only(top: em * .2),
              child: Text(
                formatDuration(at).padLeft(5, '0'),
                maxLines: 1,
                style: terminalText(
                  em * .7,
                  stamp,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [child, ...companions],
            ),
          ),
        ],
      ),
    ),
  );
}

/// 翻译、注音作为 `#` 注释行跟在正文下面。
List<Widget> _companions(
  LyricLine line, {
  required double em,
  required Color color,
  required bool translation,
  required bool pronunciation,
}) => [
  if (pronunciation && line.pronunciation != null)
    Text('# ${line.pronunciation}', style: terminalText(em * .74, color)),
  if (translation && line.translation != null)
    Text('# ${line.translation}', style: terminalText(em * .8, color)),
];

String _shown(String text) => text.trim().isEmpty ? '♪' : text;

/// 唱过的行：越旧越暗，换行时亮度和辉光缓缓退去。
class _PastLine extends StatelessWidget {
  const _PastLine({
    super.key,
    required this.line,
    required this.age,
    required this.em,
    required this.translation,
    required this.pronunciation,
    required this.onTap,
  });

  final LyricLine line;
  final int age;
  final double em;
  final bool translation, pronunciation;
  final VoidCallback onTap;

  /// 余辉：上一句还很亮，七八句之前落到底色。
  static double _level(int age) => math.max(.0, 1 - (age - 1) / 7);

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    // 刚唱完的一句从当前行的亮度（2）退下来，带着辉光淡去。
    tween: Tween(begin: age == 1 ? 2 : null, end: _level(age)),
    duration: Motion.of(context, const Duration(milliseconds: 900)),
    curve: Curves.easeOut,
    builder: (context, level, _) {
      final low = level.clamp(0.0, 1.0);
      final afterglow = (level - 1).clamp(0.0, 1.0);
      final color = afterglow > 0
          ? Color.lerp(PhosphorTone.dim, PhosphorTone.ink, afterglow)!
          : Color.lerp(
              PhosphorTone.faint,
              PhosphorTone.dim,
              low,
            )!.withValues(alpha: .55 + .45 * low);
      return _Row(
        at: line.at,
        em: em,
        stamp: PhosphorTone.faint.withValues(alpha: .5 + .5 * low),
        onTap: onTap,
        companions: _companions(
          line,
          em: em,
          color: PhosphorTone.faint.withValues(alpha: .7 + .3 * low),
          translation: translation,
          pronunciation: pronunciation,
        ),
        child: Text(
          _shown(line.text),
          style: terminalText(em, color).copyWith(
            shadows: afterglow > 0 ? PhosphorTone.glow(afterglow) : null,
          ),
        ),
      );
    },
  );
}

/// 正在唱的一行：按时间打字，光标跟在已打出的字后面。
class _LiveLine extends StatefulWidget {
  const _LiveLine({
    super.key,
    required this.line,
    required this.end,
    required this.clock,
    required this.frame,
    required this.moving,
    required this.em,
    required this.translation,
    required this.pronunciation,
    required this.onTap,
  });

  final LyricLine line;
  final Duration? end;
  final LyricsClock clock;
  final ValueListenable<double> frame;
  final bool moving;
  final double em;
  final bool translation, pronunciation;
  final VoidCallback onTap;

  @override
  State<_LiveLine> createState() => _LiveLineState();
}

class _LiveLineState extends State<_LiveLine> {
  late List<String> _chars = widget.line.text.characters.toList();
  var _typed = 0;
  var _blink = true;

  /// 每个字被打出来的那一刻（动效时钟，秒）：刚打出的字白热，随后冷却成绿。
  final _struck = <double>[];

  /// 整行打完的时刻，回车时整行闪亮一下。
  double? _doneAt;

  static const _cool = .38, _flash = .45;

  bool get _hot {
    if (!widget.moving) return false;
    final now = widget.frame.value;
    return (_struck.isNotEmpty && now - _struck.last < _cool) ||
        (_doneAt != null && now - _doneAt! < _flash);
  }

  @override
  void initState() {
    super.initState();
    _measure();
    widget.frame.addListener(_onFrame);
  }

  @override
  void didUpdateWidget(_LiveLine old) {
    super.didUpdateWidget(old);
    if (old.line != widget.line) _chars = widget.line.text.characters.toList();
    if (old.frame != widget.frame) {
      old.frame.removeListener(_onFrame);
      widget.frame.addListener(_onFrame);
    }
    _measure();
  }

  @override
  void dispose() {
    widget.frame.removeListener(_onFrame);
    super.dispose();
  }

  void _onFrame() {
    final typed = _typed, blink = _blink, hot = _hot;
    _measure();
    if (typed != _typed || blink != _blink || hot || _hot) setState(() {});
  }

  void _measure() {
    _typed = widget.moving ? _typedAt(widget.clock.now) : _chars.length;
    final now = widget.frame.value;
    if (!widget.moving) {
      _struck.clear();
      _doneAt = null;
    } else {
      if (_struck.length > _typed) _struck.length = _typed;
      while (_struck.length < _typed) {
        _struck.add(now);
      }
      if (_typed >= _chars.length && _chars.isNotEmpty) {
        _doneAt ??= now;
      } else {
        _doneAt = null;
      }
    }
    // 打完后光标约每 0.53 秒闪一次；打字时常亮。
    _blink =
        !widget.moving ||
        _typed < _chars.length ||
        (widget.frame.value / .53).floor().isEven;
  }

  int _typedAt(Duration now) {
    final line = widget.line;
    final n = _chars.length;
    if (now < line.at) return 0;
    final words = line.words;
    if (words.isEmpty) {
      final span =
          (widget.end ?? line.at + const Duration(seconds: 4)) - line.at;
      final ms = math.max(240.0, math.min(span.inMilliseconds * .55, n * 70.0));
      final f = (now - line.at).inMilliseconds / ms;
      return (f * n).ceil().clamp(0, n);
    }
    var count = 0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      final len = w.text.characters.length;
      if (now < w.start) break;
      final end =
          w.end ??
          (i + 1 < words.length
              ? words[i + 1].start
              : widget.end ?? w.start + const Duration(milliseconds: 400));
      final span = (end - w.start).inMicroseconds;
      if (span <= 0 || now >= end) {
        count += len;
        continue;
      }
      count += ((now - w.start).inMicroseconds / span * len).ceil().clamp(
        1,
        len,
      );
      break;
    }
    return count.clamp(0, n);
  }

  @override
  Widget build(BuildContext context) {
    final em = widget.em;
    final started = widget.clock.now >= widget.line.at || !widget.moving;
    final done = _typed >= _chars.length;
    final text = widget.line.text.trim().isEmpty && done
        ? '♪'
        : _chars.take(_typed).join();
    return _Row(
      at: widget.line.at,
      em: em,
      stamp: started ? PhosphorTone.accent : Colors.transparent,
      onTap: widget.onTap,
      companions: done
          ? [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: widget.moving ? 0 : 1, end: 1),
                duration: const Duration(milliseconds: 320),
                builder: (context, o, child) => Opacity(
                  opacity: o,
                  child: Transform.translate(
                    offset: Offset(0, (1 - o) * 4),
                    child: child,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _companions(
                    widget.line,
                    em: em,
                    color: PhosphorTone.dim,
                    translation: widget.translation,
                    pronunciation: widget.pronunciation,
                  ),
                ),
              ),
            ]
          : const [],
      child: Text.rich(
        TextSpan(
          children: [
            ..._spans(text, done),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _Cursor(em: em, on: _blink),
            ),
          ],
        ),
        style: terminalText(
          em,
          PhosphorTone.ink,
          weight: FontWeight.w500,
        ).copyWith(shadows: PhosphorTone.hot()),
      ),
    );
  }

  /// 已冷却的字一段画完；最近打出的几个字逐个从白热冷却到荧光绿。
  /// 整行刚打完时整行的辉光再亮一下，像按下回车。
  List<InlineSpan> _spans(String text, bool done) {
    final now = widget.frame.value;
    final flash = _doneAt == null || !widget.moving
        ? 0.0
        : (1 - (now - _doneAt!) / _flash).clamp(0.0, 1.0);
    var hotFrom = _struck.length;
    while (hotFrom > 0 && now - _struck[hotFrom - 1] < _cool) {
      hotFrom--;
    }
    final chars = text.characters.toList();
    if (!widget.moving || chars.length != _struck.length) {
      return [
        TextSpan(
          text: text,
          style: flash > 0
              ? TextStyle(shadows: PhosphorTone.hot(1 + flash))
              : null,
        ),
      ];
    }
    return [
      TextSpan(
        text: chars.take(hotFrom).join(),
        style: flash > 0
            ? TextStyle(
                color: Color.lerp(PhosphorTone.ink, Colors.white, flash * .6),
                shadows: PhosphorTone.hot(1 + flash),
              )
            : null,
      ),
      for (var i = hotFrom; i < chars.length; i++)
        () {
          final heat = 1 - ((now - _struck[i]) / _cool).clamp(0.0, 1.0);
          return TextSpan(
            text: chars[i],
            style: TextStyle(
              color: Color.lerp(PhosphorTone.ink, Colors.white, heat),
              shadows: [
                Shadow(
                  color: Color.lerp(
                    PhosphorTone.accent,
                    const Color(0xFFE8FFEC),
                    heat,
                  )!.withValues(alpha: .6 + .35 * heat),
                  blurRadius: 9 + 10 * heat,
                ),
                ...PhosphorTone.fringe,
              ],
            ),
          );
        }(),
    ];
  }
}
