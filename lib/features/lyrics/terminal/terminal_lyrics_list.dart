import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../lyric_line.dart';
import '../lyrics_clock.dart';
import 'terminal_tone.dart';
import 'terminal_usage.dart';

/// 终端样式的歌词行：时间戳、指示和正文，当前行下方附逐字进度。
///
/// 按系统字号给歌词和附加行留位。拖动列表进入浏览，点一行跳转。
/// 移植自 PC 端 `terminal_code/lyrics.rs`。
class TerminalLyricsList extends StatefulWidget {
  const TerminalLyricsList({
    super.key,
    required this.lines,
    required this.clock,
    required this.frame,
    required this.tone,
    required this.em,
    required this.cursor,
    this.focusFirst = false,
    required this.moving,
    required this.translation,
    this.pronunciation = false,
    required this.offsetLabel,
    required this.onBrowse,
    required this.onSeek,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;

  /// 播放时每帧通知，当前行据此推进逐字与打字效果。
  final ValueListenable<double> frame;
  final TerminalTone tone;
  final double em;

  /// 浏览光标所在行；跟随播放时为 null。
  final int? cursor;
  final bool focusFirst;

  /// 正在播放且允许动效：当前行才逐字打出来。
  final bool moving;
  final bool translation, pronunciation;
  final String offsetLabel;
  final ValueChanged<int> onBrowse;
  final ValueChanged<Duration> onSeek;

  static const pitch = 2.3;

  /// 放下 [rows] 行所需的高度，含当前行的进度行和（若有）翻译行。
  static double heightFor(
    int rows,
    double em, {
    bool translation = false,
    bool pronunciation = false,
  }) =>
      em *
      (rows * pitch + _extra((translation ? 1 : 0) + (pronunciation ? 1 : 0)));

  static double _extra(int secondaryRows) => 1.5 + secondaryRows * 1.4;

  @override
  State<TerminalLyricsList> createState() => _TerminalLyricsListState();
}

class _TerminalLyricsListState extends State<TerminalLyricsList> {
  double _drag = 0;

  double get _scaledEm => MediaQuery.textScalerOf(
    context,
  ).scale(widget.em).clamp(widget.em, double.infinity);
  double get _pitch => _scaledEm * TerminalLyricsList.pitch;

  void _dragBy(double dy) {
    _drag -= dy;
    final rows = (_drag / _pitch).truncate();
    if (rows != 0) {
      _drag -= rows * _pitch;
      widget.onBrowse(rows);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.clock, widget.clock.activeRows]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) =>
          _rows(context, widget.clock.value, box.maxHeight),
    ),
  );

  Widget _rows(BuildContext context, int active, double height) {
    final lines = widget.lines;
    final lit = widget.clock.activeRows.value;
    final extra = lit.contains(active)
        ? _scaledEm *
              TerminalLyricsList._extra(_secondary(lines[active]).length)
        : 0.0;
    final rows = ((height - extra + 1) / _pitch).floor().clamp(2, 12);
    final focus = widget.cursor ?? active;
    final first = widget.focusFirst
        ? focus.clamp(0, lines.length)
        : (focus - rows * 3 ~/ 8).clamp(
            0,
            (lines.length - rows).clamp(0, lines.length),
          );
    final duration = Motion.of(context, const Duration(milliseconds: 280));
    final from = (first - 1).clamp(0, lines.length);
    final to = (first + rows + 1).clamp(0, lines.length);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _drag = 0,
      onVerticalDragUpdate: (d) => _dragBy(d.primaryDelta ?? 0),
      child: ClipRect(
        child: Stack(
          children: [
            for (var i = from; i < to; i++)
              AnimatedPositioned(
                key: ValueKey(i),
                duration: duration,
                curve: Motion.emphasized,
                left: 0,
                right: 0,
                top: (i - first) * _pitch + (i > active ? extra : 0),
                // 换行时附加内容立即出现，只有位置做动画，避免把新内容挤进上一帧的单行高度。
                child: SizedBox(
                  height: _pitch + (i == active ? extra : 0),
                  child: AnimatedOpacity(
                    duration: duration,
                    opacity: lit.contains(i) || i == widget.cursor
                        ? 1
                        : 1 - ((i - focus).abs().clamp(0, 6)) * .075,
                    child: _row(i, active),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<String> _secondary(LyricLine line) => [
    if (widget.pronunciation)
      if (line.pronunciation case final text? when text.isNotEmpty) text,
    if (widget.translation)
      if (line.translationFor('') case final text? when text.isNotEmpty) text,
  ];

  Widget _row(int i, int active) {
    final t = widget.tone, em = widget.em;
    final line = widget.lines[i];
    final current = widget.clock.activeRows.value.contains(i),
        cursor = i == widget.cursor;
    final color = current
        ? t.text
        : i < active
        ? t.muted
        : t.future;
    final time = stamp(line.at, exact: true);
    final dot = time.indexOf('.');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onSeek(line.at),
      child: AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        curve: Motion.emphasized,
        decoration: BoxDecoration(
          color: current
              ? t.accent.withValues(alpha: .07)
              : cursor
              ? t.hover
              : null,
          border: Border(
            left: BorderSide(
              width: 2,
              color: current
                  ? t.accent
                  : cursor
                  ? t.accent.withValues(alpha: .45)
                  : const Color(0x00000000),
            ),
          ),
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(3),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(em * .45, em * .42, em * .3, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: em * .2),
                child: SizedBox(
                  width: em * 4.7,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: time.substring(0, dot)),
                        TextSpan(
                          text: time.substring(dot),
                          style: TextStyle(
                            color: (current || cursor ? t.accent : t.muted)
                                .withValues(alpha: .45),
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    style: terminalText(
                      em * .76,
                      current || cursor ? t.accent : t.muted,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: em * 1.3,
                child: Text(
                  current
                      ? '>'
                      : cursor
                      ? '›'
                      : '',
                  style: terminalText(em * 1.05, t.accent),
                ),
              ),
              Expanded(
                child: current
                    ? _ActiveCopy(
                        line: line,
                        end: widget.clock.endOf(i),
                        clock: widget.clock,
                        frame: widget.frame,
                        tone: t,
                        em: em,
                        moving: widget.moving,
                        secondary: i == active ? _secondary(line) : const [],
                        offsetLabel: widget.offsetLabel,
                        showDetails: i == active,
                      )
                    : Text(
                        line.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: terminalText(em * 1.18, color),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 当前行：逐字时间时已唱部分转强调色，其余按行时间先打字再闪光标；
/// 下方是逐字计数、偏移和本行进度。只有这一块逐帧重建。
class _ActiveCopy extends StatelessWidget {
  const _ActiveCopy({
    required this.line,
    required this.end,
    required this.clock,
    required this.frame,
    required this.tone,
    required this.em,
    required this.moving,
    required this.secondary,
    required this.offsetLabel,
    required this.showDetails,
  });

  final LyricLine line;
  final Duration? end;
  final LyricsClock clock;
  final ValueListenable<double> frame;
  final TerminalTone tone;
  final double em;
  final bool moving;
  final List<String> secondary;
  final String offsetLabel;
  final bool showDetails;

  /// 逐字行里还没唱到的部分的不透明度。
  static const _unsung = .62;

  /// 行时间的行最多用这么久把自己打出来。
  static const _typeIn = 480;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: frame,
    builder: (context, phase, _) {
      final t = tone;
      final now = clock.now;
      final stop = end ?? line.at + const Duration(seconds: 6);
      final spanMs = (stop - line.at).inMilliseconds;
      final elapsed = (now - line.at).inMilliseconds.clamp(0, 1 << 30);
      final progress = spanMs > 0 ? (elapsed / spanMs).clamp(0.0, 1.0) : 0.0;
      final style = terminalText(em * 1.18, t.text, weight: FontWeight.w500);
      final Widget copy;
      final String detail;
      if (line.hasWords) {
        final sung = line.sungChars(now, lineEnd: end);
        final whole = sung.floor().clamp(0, line.text.length);
        final part = sung - whole;
        final spans = <InlineSpan>[
          TextSpan(
            text: line.text.substring(0, whole),
            style: TextStyle(color: t.accent),
          ),
          if (whole < line.text.length)
            TextSpan(
              text: line.text.substring(whole, whole + 1),
              style: TextStyle(
                color: Color.lerp(
                  t.text.withValues(alpha: _unsung),
                  t.accent,
                  part,
                ),
              ),
            ),
          if (whole + 1 < line.text.length)
            TextSpan(
              text: line.text.substring(whole + 1),
              style: TextStyle(color: t.text.withValues(alpha: _unsung)),
            ),
        ];
        copy = Text.rich(
          TextSpan(children: spans),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
        final started = line.words.where((w) => w.start <= now).length;
        detail =
            'word ${_two(started)}/${_two(line.words.length)} · offset $offsetLabel';
      } else {
        final window = (spanMs * 2 ~/ 5).clamp(1, _typeIn);
        final typing = moving && elapsed < window;
        final chars = line.text.characters;
        final shown = typing
            ? ((chars.length * elapsed + window - 1) ~/ window).clamp(
                1,
                chars.length,
              )
            : chars.length;
        final caretOn = typing || phase % 1.2 < .672;
        copy = Text.rich(
          TextSpan(
            children: [
              TextSpan(text: chars.take(shown).string),
              TextSpan(
                text: ' ▉',
                style: TextStyle(
                  color: t.accent.withValues(alpha: caretOn ? 1 : .15),
                ),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
        detail = 'line timing · offset $offsetLabel';
      }
      if (!showDetails) return copy;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          copy,
          for (final text in secondary)
            Padding(
              padding: EdgeInsets.only(top: em * .2),
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: terminalText(em * .84, t.muted),
              ),
            ),
          SizedBox(height: em * .25),
          Row(
            children: [
              Flexible(
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: terminalText(em * .78, t.muted),
                ),
              ),
              SizedBox(width: em * .7),
              Container(
                width: em * 4.2,
                height: 2,
                color: t.faint,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: progress,
                  child: Container(color: t.accent.withValues(alpha: .75)),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

String _two(int n) => n.toString().padLeft(2, '0');
