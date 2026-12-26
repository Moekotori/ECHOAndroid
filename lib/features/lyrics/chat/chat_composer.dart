import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/echo_haptics.dart';
import '../../../design/motion.dart';
import '../../../design/pressable.dart';
import '../../../l10n/localization.dart';
import '../../player/player_glyphs.dart';
import '../../player/seek_scrub.dart';
import 'chat_tone.dart';

/// 底部「输入框」：两端是上一首、下一首，中间是可拖动的进度条；
/// 右侧的「发送键」是播放/暂停，不加底圆，只是一枚强调色图标。
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.tone,
    required this.position,
    required this.duration,
    required this.playing,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onSeek,
    this.canPrevious = true,
    this.canNext = true,
  });

  final ChatTone tone;

  /// 播放位置，逐帧变化。
  final ValueListenable<Duration> position;
  final Duration duration;
  final bool playing, canPrevious, canNext;
  final VoidCallback onToggle, onPrevious, onNext;
  final ValueChanged<Duration> onSeek;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer>
    with SeekBarGestures<ChatComposer> {
  /// 拖动中的目标位置（0–1）。松手才跳转，拖动时消息列表不跟着来回跳。
  double? get _drag => seekPreview;

  @override
  Object get seekTarget => (widget.position, widget.duration);
  final _seconds = ValueNotifier((0, 0));

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_syncLabels);
    _syncLabels();
  }

  @override
  void didUpdateWidget(ChatComposer old) {
    super.didUpdateWidget(old);
    if (widget.position != old.position) {
      old.position.removeListener(_syncLabels);
      widget.position.addListener(_syncLabels);
    }
    _syncLabels();
  }

  void _syncLabels() {
    final now = widget.position.value;
    _seconds.value = (now.inSeconds, (widget.duration - now).inSeconds);
  }

  @override
  void dispose() {
    widget.position.removeListener(_syncLabels);
    _seconds.dispose();
    super.dispose();
  }

  bool get _seekable => widget.duration > Duration.zero;

  @override
  Widget build(BuildContext context) {
    final tone = widget.tone;
    final l10n = context.l10n;
    final dragging = _drag != null;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 8, 8, bottom + 12),
      child: Row(
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: Motion.of(context, const Duration(milliseconds: 260)),
              curve: Curves.easeOutCubic,
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: dragging ? tone.fieldActive : tone.field,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: dragging
                      ? tone.accent.withValues(alpha: .3)
                      : tone.hairline,
                  width: .8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: tone.shadow,
                    blurRadius: 16,
                    spreadRadius: -4,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  _Skip(
                    kind: PlayerGlyphKind.previous,
                    color: tone.ink,
                    enabled: widget.canPrevious,
                    label: l10n.previousTrack,
                    onTap: widget.onPrevious,
                  ),
                  Expanded(child: _track(tone)),
                  _Skip(
                    kind: PlayerGlyphKind.next,
                    color: tone.ink,
                    enabled: widget.canNext,
                    label: l10n.nextTrack,
                    onTap: widget.onNext,
                  ),
                ],
              ),
            ),
          ),
          Pressable(
            onTap: widget.onToggle,
            scale: .82,
            semanticLabel: widget.playing ? l10n.pause : l10n.play,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: AnimatedSwitcher(
                  duration: Motion.of(
                    context,
                    const Duration(milliseconds: 320),
                  ),
                  switchInCurve: Curves.easeOutBack,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, a) => RotationTransition(
                    turns: Tween(begin: -.12, end: 0.0).animate(a),
                    child: ScaleTransition(
                      scale: a,
                      child: FadeTransition(opacity: a, child: child),
                    ),
                  ),
                  child: PlayerGlyph(
                    widget.playing
                        ? PlayerGlyphKind.pause
                        : PlayerGlyphKind.play,
                    key: ValueKey(widget.playing),
                    color: tone.accent,
                    size: 30,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _track(ChatTone tone) {
    const mono = TextStyle(
      fontSize: 11,
      letterSpacing: .4,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return ValueListenableBuilder(
      valueListenable: _seconds,
      builder: (context, _, _) {
        final total = widget.duration;
        final shown = _drag == null ? widget.position.value : total * _drag!;
        return Row(
          children: [
            SizedBox(
              width: 34,
              child: Text(
                _clock(shown),
                style: mono.copyWith(
                  color: _drag != null
                      ? tone.accent
                      : tone.ink.withValues(alpha: .62),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: seekBar(
                enabled: _seekable,
                onSeek: (f) {
                  EchoHaptics.selectionClick(context);
                  widget.onSeek(widget.duration * f);
                },
                child: SizedBox(
                  height: 46,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: _drag == null ? 0 : 1),
                    duration: Motion.of(
                      context,
                      const Duration(milliseconds: 240),
                    ),
                    curve: Curves.easeOutCubic,
                    builder: (context, grab, _) => RepaintBoundary(
                      child: CustomPaint(
                        painter: _BarPainter(
                          widget.position,
                          total,
                          _drag,
                          grab,
                          tone.accent,
                          tone.ink.withValues(alpha: .1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 40,
              child: Text(
                _seekable ? '-${_clock(total - shown)}' : '',
                textAlign: TextAlign.right,
                style: mono.copyWith(color: tone.ink.withValues(alpha: .34)),
              ),
            ),
          ],
        );
      },
    );
  }
}

String _clock(Duration d) {
  final s = d.isNegative ? Duration.zero : d;
  return '${s.inMinutes}:${(s.inSeconds % 60).toString().padLeft(2, '0')}';
}

class _Skip extends StatelessWidget {
  const _Skip({
    required this.kind,
    required this.color,
    required this.enabled,
    required this.label,
    required this.onTap,
  });
  final PlayerGlyphKind kind;
  final Color color;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: enabled ? onTap : null,
    scale: .82,
    semanticLabel: label,
    child: SizedBox.square(
      dimension: 34,
      child: Center(
        child: PlayerGlyph(
          kind,
          color: color.withValues(alpha: enabled ? .5 : .2),
          size: 18,
        ),
      ),
    ),
  );
}

/// 输入框里的进度条。拖动时变粗，并出现一根细针标出目标位置。
class _BarPainter extends CustomPainter {
  _BarPainter(
    this.position,
    this.total,
    this.drag,
    this.grab,
    this.accent,
    this.rest,
  ) : super(repaint: drag == null ? position : null);
  final ValueListenable<Duration> position;
  final Duration total;
  final double? drag;
  final double grab;
  final Color accent, rest;

  @override
  void paint(Canvas canvas, Size s) {
    final y = s.height / 2;
    final f =
        drag ??
        (total > Duration.zero
            ? (position.value.inMicroseconds / total.inMicroseconds).clamp(
                0.0,
                1.0,
              )
            : 0.0);
    final x = s.width * f;
    final p = Paint()
      ..strokeWidth = 3.5 + 2.5 * grab
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, y), Offset(s.width, y), p..color = rest);
    canvas.drawLine(Offset(0, y), Offset(x, y), p..color = accent);
    if (grab > 0) {
      canvas.drawLine(
        Offset(x, y - 6 - 5 * grab),
        Offset(x, y + 6 + 5 * grab),
        Paint()
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..color = accent.withValues(alpha: grab),
      );
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.position != position ||
      old.total != total ||
      old.drag != drag ||
      old.grab != grab ||
      old.accent != accent ||
      old.rest != rest;
}
