import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../../player/player_glyphs.dart';
import 'chat_motion.dart';
import 'chat_tone.dart';

/// 消息气泡里的正文字号与行高。
const chatTextStyle = TextStyle(fontSize: 16.5, height: 1.38);

const _translationStyle = TextStyle(fontSize: 13.5, height: 1.35);

/// 一句歌词对应的一条消息。
///
/// [live] 为真时是正在唱或即将唱的这句：内容随 [sung] 逐帧变化，
/// [pending] 时只显示「正在输入」的三个点。其余消息是静态文字。
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.tone,
    required this.text,
    required this.sung,
    this.translation,
    this.pronunciation,
    this.live = false,
    this.pending = false,
    this.lit = false,
    this.head = true,
    this.tail = true,
    this.depth = 0,
    this.heart = false,
    this.onTap,
    this.onDoubleTap,
  });

  final ChatTone tone;
  final String text;
  final String? translation, pronunciation;

  /// 当前这句已「打」出的字符数，只在 [live] 时读。
  final ValueListenable<double> sung;
  final bool live, pending, lit;

  /// 一组消息的第一条：左上角保持大圆角；组内相邻的一侧收成小圆角，几条连成一串。
  final bool head;

  /// 一组消息的最后一条：左下角收得更尖，像对话气泡的尾巴。
  final bool tail;

  /// 距最新一句隔了几句。最近三条保持清晰，越早越淡。
  final int depth;

  /// 双击收藏时在气泡右侧弹出的小红心。
  final bool heart;
  final VoidCallback? onTap, onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final fade = depth <= 2 ? 1.0 : math.max(.42, 1 - (depth - 2) * .1);
    final slow = Motion.of(context, const Duration(milliseconds: 520));
    final Widget body = live
        ? ChatLiveText(
            tone: tone,
            text: text,
            translation: translation,
            pronunciation: pronunciation,
            sung: sung,
            pending: pending,
          )
        : _StaticText(
            tone: tone,
            text: text,
            translation: translation,
            pronunciation: pronunciation,
          );
    return AnimatedOpacity(
      opacity: fade,
      duration: Motion.of(context, const Duration(milliseconds: 700)),
      curve: Curves.easeOut,
      child: Padding(
        padding: EdgeInsets.only(bottom: tail ? 20 : 3, right: 56),
        child: Align(
          alignment: Alignment.centerLeft,
          child: _PressScale(
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: slow,
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    // 始终用渐变，换句时两种底色之间平滑过渡。
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: lit
                          ? [tone.lit, tone.litEnd]
                          : [tone.bubble, tone.bubble],
                    ),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(head ? 20 : 7),
                      topRight: const Radius.circular(20),
                      bottomRight: const Radius.circular(20),
                      bottomLeft: Radius.circular(tail ? 4 : 7),
                    ),
                    border: Border.all(
                      color: lit ? const Color(0x00000000) : tone.hairline,
                      width: .6,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: lit
                            ? tone.lit.withValues(alpha: .32)
                            : tone.shadow,
                        blurRadius: lit ? 16 : 6,
                        spreadRadius: lit ? -4 : -1,
                        offset: Offset(0, lit ? 5 : 1),
                      ),
                    ],
                  ),
                  child: live ? RepaintBoundary(child: body) : body,
                ),
                // 挂在气泡右侧居中：入场动画会裁掉气泡上下沿以外的部分。
                Positioned(
                  right: -36,
                  top: 0,
                  bottom: 0,
                  child: _HeartPop(on: heart, color: tone.accent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StaticText extends StatelessWidget {
  const _StaticText({
    required this.tone,
    required this.text,
    this.translation,
    this.pronunciation,
  });
  final ChatTone tone;
  final String text;
  final String? translation, pronunciation;

  @override
  Widget build(BuildContext context) {
    final main = Text(text, style: chatTextStyle.copyWith(color: tone.pastInk));
    if (translation == null && pronunciation == null) return main;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        main,
        for (final secondary in [?pronunciation, ?translation])
          _SecondaryText(secondary, color: tone.ink.withValues(alpha: .5)),
      ],
    );
  }
}

/// 正在「输入」或正在唱的这句。气泡至少有三个点那么宽，点淡出、字淡入时宽度不跳；
/// 之后每个字按演唱进度从零宽长到全宽，气泡跟着平滑变宽。唱完后再展开翻译。
class ChatLiveText extends StatelessWidget {
  const ChatLiveText({
    super.key,
    required this.tone,
    required this.text,
    required this.sung,
    this.translation,
    this.pronunciation,
    this.pending = false,
  });

  final ChatTone tone;
  final String text;
  final String? translation, pronunciation;
  final ValueListenable<double> sung;
  final bool pending;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: sung,
    builder: (context, s, _) {
      final typing = pending || s <= 0;
      return ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 38),
        child: AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 240)),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.centerLeft,
            children: [...previous, ?current],
          ),
          child: typing
              ? ChatTypingDots(
                  key: const ValueKey('typing'),
                  color: tone.accent,
                )
              : Column(
                  key: const ValueKey('text'),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ChatTypedText(text: text, sung: s, color: tone.litInk),
                    if (pronunciation case final guide?)
                      _SecondaryText(
                        guide,
                        color: tone.litInk.withValues(alpha: .6),
                      ),
                    if (translation case final translated?)
                      ChatReveal(
                        show: s >= text.length,
                        child: _SecondaryText(
                          translated,
                          color: tone.litInk.withValues(alpha: .6),
                        ),
                      ),
                  ],
                ),
        ),
      );
    },
  );
}

class _SecondaryText extends StatelessWidget {
  const _SecondaryText(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text(text, style: _translationStyle.copyWith(color: color)),
  );
}

/// 按演唱进度「打」出来的一句：每个字从零宽长出、淡入、从下方浮到基线。
/// 西文优先按词折行，单词超过气泡宽度时按字折行。
class ChatTypedText extends StatefulWidget {
  const ChatTypedText({
    super.key,
    required this.text,
    required this.sung,
    required this.color,
  });

  final String text;
  final double sung;
  final Color color;

  @override
  State<ChatTypedText> createState() => _ChatTypedTextState();
}

class _ChatTypedTextState extends State<ChatTypedText> {
  // 只缓存正在输入的这句。已到位的字复用同一组件，只有边界字缩放和淡入。
  final _settled = <String, Widget>{};
  late List<String> _chars = widget.text.characters.toList(growable: false);

  @override
  void didUpdateWidget(ChatTypedText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _chars = widget.text.characters.toList(growable: false);
    }
    if (old.text != widget.text || old.color != widget.color) _settled.clear();
  }

  @override
  Widget build(BuildContext context) {
    final words = <Widget>[];
    var word = <Widget>[];
    void flush() {
      if (word.isEmpty) return;
      words.add(Wrap(children: word));
      word = [];
    }

    var at = 0;
    final color = widget.color;
    for (final c in _chars) {
      final p = Curves.easeOutCubic.transform(
        (widget.sung - at).clamp(0.0, 1.0),
      );
      at += c.length;
      if (p <= 0) break;
      final glyph = p == 1
          ? _settled.putIfAbsent(
              c,
              () => Text(c, style: chatTextStyle.copyWith(color: color)),
            )
          : Align(
              alignment: Alignment.centerLeft,
              widthFactor: p,
              child: Transform.translate(
                offset: Offset(0, 5 * (1 - p)),
                child: Text(
                  c,
                  style: chatTextStyle.copyWith(
                    color: color.withValues(alpha: color.a * p),
                  ),
                ),
              ),
            );
      if (_wordChar.hasMatch(c)) {
        word.add(glyph);
      } else {
        flush();
        words.add(glyph);
      }
    }
    flush();
    return Wrap(children: words);
  }
}

final _wordChar = RegExp(r"^[A-Za-z0-9À-ɏ'’\-]$");

/// 「正在输入」：三个点依次起伏。减弱动画时静止。
class ChatTypingDots extends StatefulWidget {
  const ChatTypingDots({super.key, required this.color});
  final Color color;

  @override
  State<ChatTypingDots> createState() => _ChatTypingDotsState();
}

class _ChatTypingDotsState extends State<ChatTypingDots>
    with VisualTicks, VisualLoop {
  @override
  Duration get cycle => const Duration(milliseconds: 1150);

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size(38, chatTextStyle.fontSize! * chatTextStyle.height!),
      painter: _DotsPainter(phase, widget.color),
    ),
  );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.phase, this.color) : super(repaint: phase);

  final ValueNotifier<double> phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var d = 0; d < 3; d++) {
      final t = (phase.value - d * .14) % 1;
      final bump = t < .5 ? math.sin(t * 2 * math.pi) : 0.0;
      paint.color = color.withValues(alpha: .35 + .55 * bump);
      canvas.drawCircle(
        Offset(3.5 + (size.width - 7) * d / 2, size.height / 2 - 3.2 * bump),
        3.5,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) =>
      phase != old.phase || color != old.color;
}

class _HeartPop extends StatelessWidget {
  const _HeartPop({required this.on, required this.color});
  final bool on;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: on ? 1 : 0,
    duration: Motion.of(context, Duration(milliseconds: on ? 520 : 260)),
    curve: on ? Curves.elasticOut : Curves.easeInCubic,
    child: Center(
      child: PlayerGlyph(PlayerGlyphKind.heartFilled, color: color, size: 18),
    ),
  );
}

/// 按下轻微缩小，松开回弹；同时接单击与双击。
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child, this.onTap, this.onDoubleTap});
  final Widget child;
  final VoidCallback? onTap, onDoubleTap;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  var _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null && widget.onDoubleTap == null) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap,
      onDoubleTap: widget.onDoubleTap,
      child: AnimatedScale(
        scale: _down ? .95 : 1,
        duration: Motion.of(context, Duration(milliseconds: _down ? 90 : 280)),
        curve: _down ? Curves.easeOut : Motion.springOf(context),
        child: widget.child,
      ),
    );
  }
}
