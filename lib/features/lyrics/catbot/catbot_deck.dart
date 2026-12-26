import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../lyric_line.dart';
import '../lyrics_clock.dart';
import 'catbot_frame.dart';
import 'catbot_tone.dart';

/// 歌词台：左侧一道强调色竖条，标签行、当前整句（到点整句出现，不逐字扫）、译文、
/// 下一句和句内进度。换句时旧句快速上移淡出，新句稍晚从下方滑入，两句不会半透明叠在一起。
///
/// 对应 PC 端 `catbot/lyrics.rs`；手机上把右栏的「下一句」收到当前句下方。
class CatbotDeck extends StatefulWidget {
  const CatbotDeck({
    super.key,
    required this.lines,
    required this.clock,
    required this.frame,
    required this.tone,
    required this.playing,
    this.translation = true,
    this.loading = false,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final CatbotFrame frame;
  final CatbotTone tone;
  final bool playing, translation, loading;

  @override
  State<CatbotDeck> createState() => _CatbotDeckState();
}

class _CatbotDeckState extends State<CatbotDeck>
    with SingleTickerProviderStateMixin {
  late final _swap = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
    value: 1,
  );
  late int _index = _current();
  int? _previous;

  bool get _timed =>
      widget.lines.isNotEmpty && !widget.lines.first.at.isNegative;

  /// 当前句；还没唱到第一句时为 -1。
  int _current() {
    if (!_timed) return 0;
    return widget.clock.startedAt(widget.clock.now) < 0
        ? -1
        : widget.clock.value;
  }

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_changed);
  }

  @override
  void didUpdateWidget(CatbotDeck old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_changed);
      widget.clock.addListener(_changed);
      _swap.value = 1;
      _previous = null;
      _index = _current();
    }
  }

  @override
  void dispose() {
    widget.clock.removeListener(_changed);
    _swap.dispose();
    super.dispose();
  }

  void _changed() {
    final next = _current();
    if (next == _index) return;
    final consecutive = next == _index + 1 && widget.playing;
    setState(() {
      _previous = consecutive ? _index : null;
      _index = next;
    });
    if (consecutive && !MediaQuery.disableAnimationsOf(context)) {
      _swap.forward(from: 0);
    } else {
      _swap.value = 1;
    }
  }

  LyricLine? _at(int i) =>
      i >= 0 && i < widget.lines.length ? widget.lines[i] : null;

  @override
  Widget build(BuildContext context) {
    final t = widget.tone;
    final label = catbotText(9, t.p(.52), weight: FontWeight.w600, spacing: .8);
    final n = widget.lines.length;
    final status = widget.loading
        ? 'LYRICS  //  LOADING'
        : n == 0
        ? 'LYRICS  //  NO LYRICS'
        : !_timed
        ? 'LYRICS  //  UNSYNCED'
        : 'LYRICS  //  LINE ${_two(_index + 1)} / ${_two(n)}';
    return DecoratedBox(
      decoration: BoxDecoration(color: t.p(.035)),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: ColoredBox(color: t.a(.9)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 9, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(status, style: label)),
                    _PlayState(playing: widget.playing, tone: t),
                  ],
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 94),
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: _swap,
                      builder: (context, _) => _layers(t),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _LineProgress(
                  frame: widget.frame,
                  clock: widget.clock,
                  line: _timed ? _index : -1,
                  lines: widget.lines,
                  tone: t,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _layers(CatbotTone t) {
    final v = _swap.value;
    double ease(double x, Curve c) => c.transform(x.clamp(0.0, 1.0));
    final exit = ease(v / .5, Curves.easeInOutCubic);
    final enter = ease((v - .12) / .88, Curves.easeOutQuart);
    const travel = 12.0;
    return Stack(
      children: [
        if (_previous != null && exit < 1)
          Transform.translate(
            offset: Offset(0, -travel * exit),
            child: Opacity(opacity: 1 - exit, child: _lines(_previous!, t)),
          ),
        Transform.translate(
          offset: Offset(0, travel * (1 - enter)),
          child: Opacity(opacity: enter, child: _lines(_index, t)),
        ),
      ],
    );
  }

  Widget _lines(int index, CatbotTone t) {
    final current = _timed ? _at(index) : _at(0);
    final next = _timed ? _at(index + 1) : _at(1);
    final translation = widget.translation ? current?.translation : null;
    final (main, mainColor, mainSize) = switch (current) {
      final line? => (line.text, t.primary, 22.0),
      null when widget.loading => ('LOADING', t.p(.28), 17.0),
      null when next != null => ('· · ·', t.p(.28), 17.0),
      null => ('NO LYRICS', t.p(.28), 17.0),
    };
    final nextText = next?.text ?? (current != null ? 'END' : '—');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 单行时保持原来的留白，两行歌词或较大系统字号可按内容撑高。
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 66),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Fitted(
                  main,
                  style: catbotText(
                    mainSize,
                    mainColor,
                    weight: FontWeight.w600,
                    height: 1.18,
                  ),
                  min: 15,
                ),
                if (translation != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    translation,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: catbotText(12, t.p(.66)),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Container(height: .8, color: t.i(.12)),
        const SizedBox(height: 5),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              'NEXT',
              style: catbotText(
                9,
                t.p(.52),
                weight: FontWeight.w600,
                spacing: .8,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                nextText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: catbotText(12.5, t.p(.62)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _two(int v) => v.toString().padLeft(2, '0');

/// 先按设定字号排一行，太长就缩小到 [min]，还放不下再折成两行。
class _Fitted extends StatelessWidget {
  const _Fitted(this.text, {required this.style, required this.min});

  final String text;
  final TextStyle style;
  final double min;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      final size = style.fontSize!;
      final fitted = width <= box.maxWidth
          ? size
          : math.max(min, size * box.maxWidth / width);
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(fontSize: fitted),
      );
    },
  );
}

class _PlayState extends StatelessWidget {
  const _PlayState({required this.playing, required this.tone});

  final bool playing;
  final CatbotTone tone;

  @override
  Widget build(BuildContext context) {
    final c = tone.p(.52);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (playing)
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: tone.accent,
              shape: BoxShape.circle,
            ),
          )
        else ...[
          Container(width: 1.6, height: 7, color: c),
          const SizedBox(width: 2),
          Container(width: 1.6, height: 7, color: c),
        ],
        const SizedBox(width: 6),
        Text(
          playing ? 'PLAYING' : 'PAUSED',
          style: catbotText(9, c, weight: FontWeight.w600, spacing: .8),
        ),
      ],
    );
  }
}

/// 当前句从开始到结束的进度和起止时间。
class _LineProgress extends StatelessWidget {
  const _LineProgress({
    required this.frame,
    required this.clock,
    required this.line,
    required this.lines,
    required this.tone,
  });

  final CatbotFrame frame;
  final LyricsClock clock;
  final int line;
  final List<LyricLine> lines;
  final CatbotTone tone;

  @override
  Widget build(BuildContext context) {
    if (line < 0 || line >= lines.length) {
      return const SizedBox(height: 12);
    }
    final start = lines[line].at;
    final end =
        clock.endOf(line) ??
        (line + 1 < lines.length ? lines[line + 1].at : frame.duration);
    final span = math.max(1, (end - start).inMicroseconds);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 12),
      child: Row(
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: frame,
              builder: (context, _) {
                final at = frame.shown - clock.delay;
                final p = ((at - start).inMicroseconds / span).clamp(0.0, 1.0);
                return CustomPaint(
                  size: const Size.fromHeight(12),
                  painter: _Rule(p, tone),
                );
              },
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${catbotShortClock(start)} — ${catbotShortClock(end)}',
            style: catbotText(9, tone.p(.46)),
          ),
        ],
      ),
    );
  }
}

class _Rule extends CustomPainter {
  _Rule(this.progress, this.tone);

  final double progress;
  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2 - 1;
    canvas.drawRect(
      Rect.fromLTWH(0, y, size.width, 2),
      Paint()..color = tone.i(.08),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, y, size.width * progress, 2),
      Paint()..color = tone.accent,
    );
  }

  @override
  bool shouldRepaint(_Rule old) => old.progress != progress || old.tone != tone;
}
