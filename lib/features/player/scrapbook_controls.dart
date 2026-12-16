import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../lyrics/styles/scrapbook_ink.dart';
import 'hold_scrub.dart';
import 'player_controller.dart';
import 'player_glyphs.dart';

/// 「手帐拼贴」的播放键组：上一首、纸贴纸播放键（外面一圈笔圈）、下一首。
/// [compact] 用在歌词页，两侧可再放播放方式和队列。
class ScrapbookTransport extends StatelessWidget {
  const ScrapbookTransport({
    super.key,
    required this.player,
    required this.onScrub,
    this.compact = false,
    this.leading,
    this.trailing,
  });

  final PlayerController player;
  final VoidCallback? onScrub;
  final bool compact;
  final Widget? leading, trailing;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final playing = player.playing || player.buffering;
    Widget skip(bool forward) => HoldScrub(
      player: player,
      forward: forward,
      onSeek: onScrub,
      child: _SkipKey(
        forward: forward,
        size: compact ? 46 : 52,
        label: forward ? l10n.nextTrack : l10n.previousTrack,
        onTap: forward ? player.next : player.previous,
      ),
    );
    final play = _StickerKey(
      playing: playing,
      size: compact ? 58 : 76,
      label: playing ? l10n.pause : l10n.play,
      onTap: player.toggle,
    );
    if (compact) {
      final row = Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          if (leading case final widget?) Flexible(child: widget),
          skip(false),
          play,
          skip(true),
          if (trailing case final widget?) Flexible(child: widget),
        ],
      );
      return Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: row,
      );
    }
    return Padding(
      // 笔圈和右上角的短线伸出贴纸外，上下留出位置。
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          skip(false),
          const SizedBox(width: 38),
          play,
          const SizedBox(width: 38),
          skip(true),
        ],
      ),
    );
  }
}

/// 白色圆贴纸播放键。播放、暂停切换时笔圈重新画一遍，播放时右上角冒三笔短线。
class _StickerKey extends StatefulWidget {
  const _StickerKey({
    required this.playing,
    required this.size,
    required this.label,
    required this.onTap,
  });

  final bool playing;
  final double size;
  final String label;
  final VoidCallback onTap;

  @override
  State<_StickerKey> createState() => _StickerKeyState();
}

class _StickerKeyState extends State<_StickerKey>
    with SingleTickerProviderStateMixin {
  late final _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
    value: 1,
  );

  @override
  void didUpdateWidget(_StickerKey old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing && !Motion.reduced(context)) {
      _loop.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Pressable(
      scale: .93,
      semanticLabel: widget.label,
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onTap();
      },
      child: SizedBox.square(
        dimension: s,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -s * .224,
              top: -s * .2,
              width: s * 1.474,
              height: s * 1.42,
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: widget.playing ? 1 : 0),
                  duration: Motion.of(
                    context,
                    const Duration(milliseconds: 400),
                  ),
                  curve: const Cubic(.3, 1.6, .5, 1),
                  builder: (context, spark, _) => CustomPaint(
                    painter: _PenLoop(
                      draw: CurvedAnimation(
                        parent: _loop,
                        curve: const Cubic(.45, .05, .25, 1),
                      ),
                      spark: spark,
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Transform.rotate(
                angle: -.07,
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      center: Alignment(-.4, -.64),
                      radius: 1,
                      colors: [Color(0xFFFFFFFF), Color(0xFFFBF7EE)],
                      stops: [0, .55],
                    ),
                    boxShadow: [
                      BoxShadow(color: Color(0x0D3C2D1E), spreadRadius: 1),
                      BoxShadow(
                        color: Color(0x1A3C2D1E),
                        offset: Offset(0, 1),
                        blurRadius: 1,
                      ),
                      BoxShadow(
                        color: Color(0x733C2D1E),
                        offset: Offset(0, 12),
                        blurRadius: 20,
                        spreadRadius: -10,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.fast),
                transitionBuilder: (child, t) =>
                    ScaleTransition(scale: t, child: child),
                child: CustomPaint(
                  key: ValueKey(widget.playing),
                  size: Size.square(s * .42),
                  painter: _HandPlayGlyph(pause: widget.playing),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 印章色的笔圈，收笔不闭合，甩出去一点；右上角三笔短线表示正在响。
class _PenLoop extends CustomPainter {
  _PenLoop({required this.draw, required this.spark}) : super(repaint: draw);

  final Animation<double> draw;
  final double spark;

  static final _path = Path()
    ..moveTo(62, 12)
    ..cubicTo(88, 13, 102, 33, 99, 57)
    ..cubicTo(96, 82, 74, 98, 50, 96)
    ..cubicTo(25, 94, 10, 75, 13, 50)
    ..cubicTo(16, 26, 36, 10, 60, 13)
    ..cubicTo(70, 14, 79, 19, 86, 26);

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 112, size.height / 108)
      ..translate(56, 54)
      ..rotate(-12 * math.pi / 180)
      ..translate(-56, -54);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = ScrapbookInk.spot.withValues(alpha: .9)
      ..strokeWidth = 1.7 * 112 / size.width;
    final t = draw.value;
    if (t >= 1) {
      canvas.drawPath(_path, pen);
    } else if (t > 0) {
      final metric = _path.computeMetrics().first;
      canvas.drawPath(metric.extractPath(0, metric.length * t), pen);
    }
    if (spark > .01) {
      canvas
        ..translate(86, 16)
        ..scale(.4 + .6 * spark)
        ..translate(-86, -16);
      pen
        ..strokeWidth = pen.strokeWidth * 1.12
        ..color = ScrapbookInk.spot.withValues(alpha: .9 * spark.clamp(0, 1));
      canvas
        ..drawLine(const Offset(92, 14), const Offset(97, 6), pen)
        ..drawLine(const Offset(99, 22), const Offset(107, 19), pen)
        ..drawLine(const Offset(84, 9), const Offset(85, 1), pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PenLoop old) => old.draw != draw || old.spark != spark;
}

/// 手画的暂停（两笔略不等长的竖线）和播放（圆角三角）。
class _HandPlayGlyph extends CustomPainter {
  const _HandPlayGlyph({required this.pause});

  final bool pause;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    canvas
      ..save()
      ..scale(k)
      ..translate(12, 12)
      ..rotate(-.07)
      ..translate(-12, -12);
    final pen = Paint()
      ..color = ScrapbookInk.ink
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (pause) {
      pen
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.2;
      canvas
        ..drawLine(const Offset(9.6, 7.6), const Offset(9.4, 16.5), pen)
        ..drawLine(const Offset(14.6, 7.4), const Offset(14.8, 16.4), pen);
    } else {
      final path = Path()
        ..moveTo(8.6, 6.4)
        ..cubicTo(12, 8.4, 15, 10.2, 18.2, 12)
        ..cubicTo(15, 13.9, 12, 15.6, 8.6, 17.6)
        ..close();
      canvas
        ..drawPath(path, pen..style = PaintingStyle.fill)
        ..drawPath(
          path,
          pen
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HandPlayGlyph old) => old.pause != pause;
}

/// 手画的上一首、下一首；按下时后面冒出一块荧光笔色斑。
class _SkipKey extends StatefulWidget {
  const _SkipKey({
    required this.forward,
    required this.size,
    required this.label,
    required this.onTap,
  });

  final bool forward;
  final double size;
  final String label;
  final VoidCallback onTap;

  @override
  State<_SkipKey> createState() => _SkipKeyState();
}

class _SkipKeyState extends State<_SkipKey> {
  bool _down = false;

  void _press(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Listener(
      onPointerDown: (_) => _press(true),
      onPointerUp: (_) => _press(false),
      onPointerCancel: (_) => _press(false),
      child: Pressable(
        scale: .9,
        semanticLabel: widget.label,
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: SizedBox.square(
          dimension: s,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedScale(
                scale: _down ? 1 : .6,
                duration: Motion.of(context, const Duration(milliseconds: 350)),
                curve: const Cubic(.3, 1.5, .5, 1),
                child: AnimatedOpacity(
                  opacity: _down ? .7 : 0,
                  duration: Motion.of(
                    context,
                    const Duration(milliseconds: 250),
                  ),
                  child: Transform.rotate(
                    angle: -.17,
                    child: Container(
                      width: s * .7,
                      height: s * .66,
                      decoration: const BoxDecoration(
                        color: ScrapbookInk.marker,
                        borderRadius: BorderRadius.all(
                          Radius.elliptical(20, 16),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              CustomPaint(
                size: Size.square(s * .52),
                painter: _HandSkipGlyph(forward: widget.forward),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HandSkipGlyph extends CustomPainter {
  const _HandSkipGlyph({required this.forward});

  final bool forward;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    canvas.save();
    if (forward) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    canvas.scale(k);
    final pen = Paint()
      ..color = ScrapbookInk.ink
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6;
    canvas.drawLine(const Offset(5.5, 6.2), const Offset(5.8, 17.8), pen);
    final triangle = Path()
      ..moveTo(19, 6.6)
      ..cubicTo(15, 9, 12.5, 10.6, 9.6, 12)
      ..cubicTo(12.6, 13.5, 15.2, 15.2, 19, 17.6)
      ..close();
    canvas
      ..drawPath(triangle, pen..strokeWidth = 2.2)
      ..drawPath(triangle, pen..style = PaintingStyle.fill)
      ..restore();
  }

  @override
  bool shouldRepaint(_HandSkipGlyph old) => old.forward != forward;
}

/// 封面页最下面一排：剪切线，下面是投送、播放方式、队列、歌词，图标配手写小字。
/// 开着的一项（播放方式不是顺序、正在投送、歌词页已打开）用荧光笔涂底。
class ScrapbookToolRow extends StatelessWidget {
  const ScrapbookToolRow({
    super.key,
    required this.casting,
    required this.onCast,
    required this.mode,
    required this.onMode,
    required this.onModes,
    required this.onQueue,
    required this.onLyrics,
    required this.lyricsOpen,
    this.extra,
  });

  final bool casting, lyricsOpen;
  final VoidCallback onCast, onQueue, onModes;
  final VoidCallback? onMode, onLyrics;
  final PlayMode mode;

  /// 插件入口，有插件时排在最后。
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tools = <Widget>[
      _Tool(
        kind: casting ? PlayerGlyphKind.casting : PlayerGlyphKind.cast,
        word: l10n.castShort,
        label: l10n.castToOtherDevices,
        on: casting,
        onTap: onCast,
      ),
      if (onMode case final cycle?)
        _Tool(
          kind: switch (mode) {
            PlayMode.sequential => PlayerGlyphKind.sequential,
            PlayMode.loopAll => PlayerGlyphKind.repeat,
            PlayMode.loopOne => PlayerGlyphKind.repeatOne,
            PlayMode.shuffle => PlayerGlyphKind.shuffle,
            PlayMode.smartRadio => PlayerGlyphKind.smartRadio,
          },
          word: mode.localizedLabel(l10n),
          label: l10n.playModeSemantics(mode.localizedLabel(l10n)),
          on: mode != PlayMode.sequential,
          onTap: cycle,
          onLongPress: onModes,
        ),
      _Tool(
        kind: PlayerGlyphKind.queue,
        word: l10n.playQueue,
        label: l10n.playQueue,
        onTap: onQueue,
      ),
      if (onLyrics case final open?)
        Tooltip(
          message: lyricsOpen ? l10n.retroShowCover : l10n.lyrics,
          child: _Tool(
            kind: lyricsOpen
                ? PlayerGlyphKind.lyricsOn
                : PlayerGlyphKind.lyrics,
            word: l10n.lyrics,
            label: lyricsOpen ? l10n.retroShowCover : l10n.lyrics,
            on: lyricsOpen,
            onTap: open,
          ),
        ),
      ?extra,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: SizedBox(
            height: 14,
            child: CustomPaint(painter: _CutLine(), child: SizedBox.expand()),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [for (final tool in tools) Expanded(child: tool)],
        ),
      ],
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({
    required this.kind,
    required this.word,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.on = false,
  });

  final PlayerGlyphKind kind;
  final String word, label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool on;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .9,
    semanticLabel: label,
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    onLongPress: onLongPress,
    child: SizedBox(
      height: 52,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          PlayerGlyph(
            kind,
            size: 21,
            color: on ? ScrapbookInk.spot : ScrapbookInk.ink,
          ),
          const SizedBox(height: 4),
          ScrapbookMarker(
            on: on,
            height: 7,
            bottom: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                word,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontFamily: ScrapbookInk.hand,
                  fontFamilyFallback: ScrapbookInk.handFallback,
                  fontSize: 12.5,
                  height: 1.2,
                  color: on ? ScrapbookInk.ink : ScrapbookInk.soft(.62),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 手帐上的剪切线：左端一把小剪刀，后面一道虚线。
class _CutLine extends CustomPainter {
  const _CutLine();

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ScrapbookInk.soft(.38)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    // 剪刀：两个指环，两片刀刃朝右张开。
    canvas
      ..drawCircle(Offset(3.5, y - 3.6), 2.6, pen)
      ..drawCircle(Offset(3.5, y + 3.6), 2.6, pen)
      ..drawLine(Offset(5.6, y - 2.2), Offset(15, y + 3.4), pen)
      ..drawLine(Offset(5.6, y + 2.2), Offset(15, y - 3.4), pen);
    for (var x = 24.0; x < size.width; x += 8) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + 4, size.width), y),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_CutLine old) => false;
}

/// 进度条下的打孔票根：音质结论用印章色，后面是格式。
class ScrapbookTicket extends StatelessWidget {
  const ScrapbookTicket({super.key, required this.verdict, this.format});

  final String verdict;
  final String? format;

  @override
  Widget build(BuildContext context) {
    TextStyle mono(Color color) => TextStyle(
      fontFamily: 'EchoMono',
      fontWeight: FontWeight.w500,
      fontSize: 9.5,
      height: 1.2,
      letterSpacing: 1.1,
      color: color,
    );
    return DecoratedBox(
      decoration: const ShapeDecoration(
        color: ScrapbookInk.ticket,
        shape: _TicketShape(),
      ),
      child: SizedBox(
        height: 22,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  verdict.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: mono(ScrapbookInk.spot),
                ),
              ),
              if (format case final f? when f.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: CustomPaint(
                    size: const Size(1, 12),
                    painter: _DashedRule(),
                  ),
                ),
                Flexible(
                  child: Text(
                    f.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: mono(ScrapbookInk.ink),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DashedRule extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ScrapbookInk.soft(.38)
      ..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 3) {
      canvas.drawLine(Offset(.5, y), Offset(.5, y + 1.5), pen);
    }
  }

  @override
  bool shouldRepaint(_DashedRule old) => false;
}

/// 票根轮廓：两端各打一个半圆孔。
class _TicketShape extends ShapeBorder {
  const _TicketShape();

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const r = 4.0;
    final notch = Path()
      ..addOval(Rect.fromCircle(center: rect.centerLeft, radius: r))
      ..addOval(Rect.fromCircle(center: rect.centerRight, radius: r));
    return Path.combine(PathOperation.difference, Path()..addRect(rect), notch);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// 手帐进度条：已播部分是一道略有起伏的墨线，未播部分是缝线似的虚线，
/// 播放头是一枚印章色图钉。
void paintScrapbookRail(
  Canvas canvas,
  Size size, {
  required double fraction,
  required Color ink,
  required Color pin,
  required bool engaged,
}) {
  const inset = 9.0, segments = 22;
  final y = size.height / 2;
  final span = size.width - inset * 2;
  double wobble(int i) => (_wobble[i % _wobble.length]) * .8;
  Offset at(double x) {
    final u = ((x - inset) / span * segments).clamp(0.0, segments.toDouble());
    final i = u.floor().clamp(0, segments - 1);
    final f = u - i;
    return Offset(x, y + wobble(i) + (wobble(i + 1) - wobble(i)) * f);
  }

  final head = inset + span * fraction.clamp(0.0, 1.0);
  Path trace(double from, double to) {
    final path = Path()..moveTo(from, at(from).dy);
    for (var i = 1; i <= segments; i++) {
      final x = inset + span * i / segments;
      if (x <= from) continue;
      if (x >= to) break;
      path.lineTo(x, at(x).dy);
    }
    return path..lineTo(to, at(to).dy);
  }

  final pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  // 虚线：沿同一条起伏走，五像素一段。
  final rest = trace(
    math.min(head + 8, size.width - inset),
    size.width - inset,
  );
  pen
    ..color = ink.withValues(alpha: .38)
    ..strokeWidth = 1.6;
  for (final metric in rest.computeMetrics()) {
    for (var d = 0.0; d < metric.length; d += 10) {
      canvas.drawPath(
        metric.extractPath(d, math.min(d + 5, metric.length)),
        pen,
      );
    }
  }
  if (head > inset) {
    canvas.drawPath(
      trace(inset, head),
      pen
        ..color = ink
        ..strokeWidth = engaged ? 3.2 : 2.6,
    );
  }
  final center = at(head);
  final radius = engaged ? 11.0 : 9.0;
  canvas
    ..drawCircle(
      center + const Offset(0, 2.5),
      radius,
      Paint()
        ..color = const Color(0x593C1E14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    )
    ..drawCircle(center, radius, Paint()..color = pin)
    ..drawCircle(
      center + Offset(-radius * .3, -radius * .36),
      radius * .22,
      Paint()..color = const Color(0xB3FFFFFF),
    );
}

const _wobble = [
  .3,
  -.5,
  .2,
  .6,
  -.3,
  -.6,
  .1,
  .5,
  -.2,
  .4,
  -.6,
  .3,
  .0,
  -.4,
  .6,
  -.1,
  .2,
  -.5,
  .4,
  -.3,
  .5,
  -.2,
  .1,
];
