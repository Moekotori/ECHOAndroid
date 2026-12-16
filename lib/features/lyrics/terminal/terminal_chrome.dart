import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/localization.dart';

import '../../../design/motion.dart';
import 'terminal_tone.dart';
import 'terminal_usage.dart';
import '../../player/seek_scrub.dart';

/// 终端页的小部件：顶栏、键帽、进度、扫光文字和入场动效。

Text termText(
  String s,
  double size,
  Color c, {
  FontWeight? weight,
  int maxLines = 1,
  Key? key,
}) => Text(
  s,
  key: key,
  maxLines: maxLines,
  overflow: TextOverflow.ellipsis,
  style: terminalText(size, c, weight: weight),
);

/// 顶栏：左侧下拉箭头收起播放页，中间像终端标签页的标题，右侧在线状态与命令入口。
class TerminalTopBar extends StatelessWidget {
  const TerminalTopBar({
    super.key,
    required this.tone,
    required this.em,
    required this.playing,
    required this.phase,
    required this.onClose,
    required this.onMenu,
  });

  final TerminalTone tone;
  final double em;
  final bool playing;
  final ValueListenable<double> phase;
  final VoidCallback onClose, onMenu;

  @override
  Widget build(BuildContext context) {
    final t = tone;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          _IconTap(
            label: context.l10n.closePlayer,
            onTap: onClose,
            child: CustomPaint(
              size: const Size(18, 18),
              painter: _ChevronPainter(t.text),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'echo',
                    style: TextStyle(
                      color: t.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    text: ' — ~/music',
                    style: TextStyle(color: t.muted),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: terminalText(em * .9, t.text),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: phase,
            builder: (context, p, _) {
              final pulse = playing && !Motion.reduced(context)
                  ? .55 + .45 * (.5 + .5 * math.cos(p * math.pi * 1.4))
                  : 1.0;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (playing ? t.ok : t.muted).withValues(
                        alpha: pulse,
                      ),
                    ),
                  ),
                  SizedBox(width: em * .45),
                  AnimatedSwitcher(
                    duration: Motion.of(context, Motion.fast),
                    child: termText(
                      playing ? 'LIVE' : 'PAUSED',
                      em * .76,
                      playing ? t.ok : t.muted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(width: 4),
          _IconTap(
            label: context.l10n.terminalCommands,
            onTap: onMenu,
            child: termText('⋯', em * 1.3, t.text),
          ),
        ],
      ),
    );
  }
}

class _IconTap extends StatelessWidget {
  const _IconTap({
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: SizedBox(width: 44, height: 44, child: Center(child: child)),
    ),
  );
}

/// 细线下拉箭头，和终端里的字一样粗细。
class _ChevronPainter extends CustomPainter {
  _ChevronPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(w * .18, h * .36)
        ..lineTo(w * .5, h * .66)
        ..lineTo(w * .82, h * .36),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.miter,
    );
  }

  @override
  bool shouldRepaint(_ChevronPainter old) => old.color != color;
}

/// 键帽样式的按钮。按下时像终端里的反色选区：底色填满、文字反白。
class TerminalKey extends StatefulWidget {
  const TerminalKey({
    super.key,
    required this.tone,
    required this.em,
    required this.label,
    required this.onTap,
    this.accent = false,
    this.semantics,
  });

  final TerminalTone tone;
  final double em;
  final String label;
  final VoidCallback? onTap;
  final bool accent;
  final String? semantics;

  @override
  State<TerminalKey> createState() => _TerminalKeyState();
}

class _TerminalKeyState extends State<TerminalKey> {
  bool _down = false;

  void _press(bool down) {
    if (down != _down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tone, em = widget.em;
    final enabled = widget.onTap != null;
    final ink = widget.accent ? t.accent : t.text;
    final duration = Motion.of(context, const Duration(milliseconds: 90));
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semantics,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _press(true) : null,
        onTapCancel: () => _press(false),
        onTapUp: (_) => _press(false),
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                widget.onTap!();
              }
            : null,
        child: AnimatedScale(
          duration: duration,
          scale: _down ? .95 : 1,
          child: AnimatedContainer(
            duration: duration,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 36),
            padding: EdgeInsets.symmetric(horizontal: em * .65),
            decoration: BoxDecoration(
              color: _down
                  ? ink
                  : widget.accent
                  ? t.accent.withValues(alpha: .08)
                  : null,
              border: Border.all(
                color: widget.accent || _down ? ink : t.border,
              ),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedDefaultTextStyle(
                  duration: duration,
                  style: terminalText(
                    em * .8,
                    _down ? t.bg : ink.withValues(alpha: enabled ? 1 : .4),
                    weight: widget.accent ? FontWeight.w600 : null,
                  ),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 状态动词上扫过的一道亮色，表示「还在干活」。
class TerminalShimmer extends StatelessWidget {
  const TerminalShimmer({
    super.key,
    required this.text,
    required this.phase,
    required this.style,
    required this.glow,
  });

  final String text;

  /// 为 null 时不扫光。
  final double? phase;
  final TextStyle style;
  final Color glow;

  @override
  Widget build(BuildContext context) {
    final p = phase;
    if (p == null) return Text(text, style: style, maxLines: 1);
    final chars = text.characters.toList();
    final head = (p * 9) % (chars.length + 8) - 4;
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, ch) in chars.indexed)
            TextSpan(
              text: ch,
              style: TextStyle(
                color: Color.lerp(
                  style.color,
                  glow,
                  (1 - (i - head).abs() / 2.6).clamp(0.0, 1.0),
                ),
              ),
            ),
        ],
      ),
      maxLines: 1,
      style: style,
    );
  }
}

/// 可拖动的进度：上方时间，下方刻度与滑块；拖动时显示目标时间。
class TerminalPlayhead extends StatefulWidget {
  const TerminalPlayhead({
    super.key,
    required this.tone,
    required this.em,
    required this.frame,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.track,
  });

  final TerminalTone tone;
  final double em;
  final ValueListenable<double> frame;
  final Duration Function() position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;

  /// 当前曲目的标识；拖动途中它或 [duration] 变了，这次拖动作废。
  final Object? track;

  @override
  State<TerminalPlayhead> createState() => _TerminalPlayheadState();
}

class _TerminalPlayheadState extends State<TerminalPlayhead> {
  late final _drag = SeekScrub(
    identity: () => (widget.track, widget.duration),
    onVoid: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void didUpdateWidget(TerminalPlayhead old) {
    super.didUpdateWidget(old);
    _drag.check();
  }

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  void _end() {
    final had = _drag.active;
    final to = _drag.end();
    if (to != null) widget.onSeek(widget.duration * to);
    if (had) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tone, em = widget.em;
    final total = widget.duration;
    return ValueListenableBuilder(
      valueListenable: widget.frame,
      builder: (context, _, _) {
        final pos = widget.position();
        final ms = total.inMilliseconds;
        final scrub = _drag.fraction;
        final at = ms > 0
            ? (scrub ?? pos.inMilliseconds / ms).clamp(0.0, 1.0)
            : 0.0;
        final left = ms > 0 ? 100 - pos.inMilliseconds * 100 ~/ ms : 100;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                termText(
                  scrub == null ? stamp(pos) : 'seek → ${stamp(total * scrub)}',
                  em * .8,
                  scrub == null ? t.text : t.accent,
                ),
                const Spacer(),
                if (left < 15 && scrub == null && ms > 0)
                  termText(
                    'Context left until auto-compact: $left%',
                    em * .72,
                    left <= 5 ? t.accent : t.muted,
                  )
                else
                  termText(ms > 0 ? stamp(total) : '--:--', em * .8, t.muted),
              ],
            ),
            LayoutBuilder(
              builder: (context, box) {
                double frac(double x) => (x / box.maxWidth).clamp(0.0, 1.0);
                return SeekPointerGuard(
                  onAbort: () {
                    if (_drag.cancel()) setState(() {});
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: ms > 0
                        ? (d) => setState(
                            () => _drag.start(frac(d.localPosition.dx)),
                          )
                        : null,
                    onHorizontalDragUpdate: (d) {
                      if (_drag.move(frac(d.localPosition.dx))) setState(() {});
                    },
                    onHorizontalDragEnd: (_) => _end(),
                    onHorizontalDragCancel: () {
                      if (_drag.cancel()) setState(() {});
                    },
                    onTapUp: ms > 0
                        ? (d) => widget.onSeek(total * frac(d.localPosition.dx))
                        : null,
                    child: SizedBox(
                      height: 26,
                      child: CustomPaint(
                        painter: _PlayheadPainter(at, t, scrub != null),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _PlayheadPainter extends CustomPainter {
  _PlayheadPainter(this.at, this.tone, this.scrubbing);

  final double at;
  final TerminalTone tone;
  final bool scrubbing;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2 + 2;
    final tick = Paint()
      ..color = tone.border
      ..strokeWidth = 1;
    // 刻度：IN · · MID · · OUT
    for (var i = 0; i <= 12; i++) {
      final x = (size.width - 1) * i / 12;
      canvas.drawLine(
        Offset(x, y - (i % 6 == 0 ? 7 : 4)),
        Offset(x, y - 2),
        tick,
      );
    }
    final line = Paint()..strokeWidth = 2;
    line.color = tone.faint;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    line.color = tone.accent;
    final x = size.width * at;
    canvas.drawLine(Offset(0, y), Offset(x, y), line);
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(x.clamp(3, size.width - 3), y),
        width: scrubbing ? 8 : 6,
        height: scrubbing ? 16 : 12,
      ),
      line,
    );
  }

  @override
  bool shouldRepaint(_PlayheadPainter old) =>
      old.at != at || old.tone != tone || old.scrubbing != scrubbing;
}

/// 入场：像终端逐段输出，按 [order] 依次淡入并上移几像素。挂载时播一次。
class TerminalBoot extends StatelessWidget {
  const TerminalBoot({super.key, required this.order, required this.child});

  final int order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final step = Motion.of(context, const Duration(milliseconds: 70));
    final run = Motion.of(context, const Duration(milliseconds: 380));
    if (run == Duration.zero) return child;
    final total = step * order + run;
    final start = (step * order).inMicroseconds / total.inMicroseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      curve: Interval(start, 1, curve: Motion.emphasized),
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (1 - v) * 8),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// 打字机：文字变化时从头逐字打出，末尾跟一个块状光标，打完光标消失。
class TerminalTypeText extends StatelessWidget {
  const TerminalTypeText(
    this.text, {
    super.key,
    required this.style,
    required this.caret,
    this.perChar = const Duration(milliseconds: 28),
  });

  final String text;
  final TextStyle style;
  final Color caret;
  final Duration perChar;

  @override
  Widget build(BuildContext context) {
    final chars = text.characters;
    final total = Motion.of(context, perChar * chars.length.clamp(1, 40));
    if (total == Duration.zero) {
      return Text(
        text,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    return TweenAnimationBuilder<double>(
      key: ValueKey(text),
      tween: Tween(begin: 0, end: 1),
      duration: total,
      builder: (context, v, _) {
        final shown = (chars.length * v).ceil();
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: chars.take(shown).string),
              if (v < 1)
                TextSpan(
                  text: '▉',
                  style: TextStyle(color: caret),
                ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      },
    );
  }
}

/// 新出现的一行：从上方滑入并淡入，挂载时播一次。
class TerminalArrive extends StatelessWidget {
  const TerminalArrive({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, Motion.medium);
    if (d == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: d,
      curve: Motion.emphasized,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (v - 1) * 6),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
