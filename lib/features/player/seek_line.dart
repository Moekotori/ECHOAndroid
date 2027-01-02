import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/single_pointer_guard.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../lyrics/styles/legacy_lyrics_look.dart';
import 'player_controller.dart';
import 'record_sleeve.dart';
import 'scrapbook_controls.dart';
import 'seek_scrub.dart';

/// 播放页进度条按歌曲时长采样，拖动时立即跟手并显示预览时间。
class SeekLine extends StatefulWidget {
  const SeekLine({
    super.key,
    required this.player,
    required this.color,
    this.gradient,
    this.center,
    this.legacy,
    this.sleeve = false,
    this.sleeveLyrics = false,
  });
  final PlayerController player;
  final Color color;
  final LinearGradient? gradient;
  final LegacyLyricsLook? legacy;
  final bool sleeve, sleeveLyrics;

  /// 放在两个时间之间，例如音质标签。
  final Widget? center;

  @override
  State<SeekLine> createState() => _SeekLineState();
}

class _SeekLineState extends State<SeekLine> with VisualTicks {
  final _fraction = ValueNotifier(0.0);
  final _seconds = ValueNotifier((0, 0));
  late SeekScrub _scrub = _newScrub();

  SeekScrub _newScrub() => SeekScrub(
    identity: () => seekIdentity(widget.player),
    changes: widget.player,
    onVoid: _settle,
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(SeekLine old) {
    super.didUpdateWidget(old);
    if (!identical(old.player, widget.player)) {
      _scrub.dispose();
      _scrub = _newScrub();
    }
    _sync();
  }

  void _sync() {
    final ticking =
        widget.player.playing &&
        widget.player.duration > Duration.zero &&
        !_scrub.active;
    visualRate = ticking
        ? VisualRate.forTrack(widget.player.duration, widget.player.speed)
        : null;
    _updatePosition();
  }

  @override
  void onVisualTick(Duration delta) => _updatePosition();

  void _updatePosition() {
    final player = widget.player;
    final total = player.duration.inMilliseconds;
    final drag = _scrub.fraction;
    final ms = drag == null
        ? player.position.inMilliseconds.clamp(0, total)
        : (total * drag).round();
    _fraction.value = drag ?? (total > 0 ? ms / total : 0);
    final elapsed = ms ~/ 1000;
    final remaining = (total - ms) ~/ 1000;
    if (_seconds.value.$1 != elapsed || _seconds.value.$2 != remaining) {
      _seconds.value = (elapsed, remaining);
    }
  }

  @override
  void dispose() {
    _scrub.dispose();
    _fraction.dispose();
    _seconds.dispose();
    super.dispose();
  }

  double _at(Offset local, double width) {
    if (!widget.sleeve) return (local.dx / width).clamp(0.0, 1.0);
    final inset = _sleeveInset(width);
    final x = Directionality.of(context) == TextDirection.rtl
        ? width - local.dx
        : local.dx;
    return ((x - inset) / (width - inset * 2)).clamp(0.0, 1.0);
  }

  void _begin(Offset local, double width) {
    if (width <= 0 || widget.player.duration <= Duration.zero) return;
    setState(() => _scrub.start(_at(local, width)));
    _sync();
  }

  void _move(Offset local, double width) {
    if (width > 0 && _scrub.move(_at(local, width))) _updatePosition();
  }

  /// 松手才跳转一次；途中切歌或时长变化时这次拖动已作废，不跳。
  void _commit() {
    final had = _scrub.active;
    final fraction = _scrub.end();
    if (fraction != null) {
      EchoHaptics.selectionClick(context);
      widget.player.seek(widget.player.duration * fraction);
    }
    if (had) _settle();
  }

  void _cancel() {
    if (_scrub.cancel()) _settle();
  }

  void _settle() {
    if (!mounted) return;
    setState(() {});
    _sync();
  }

  void _seekBy(int seconds) {
    final player = widget.player;
    final duration = player.duration.inMilliseconds;
    if (duration <= 0) return;
    final next = (player.position.inMilliseconds + seconds * 1000).clamp(
      0,
      duration,
    );
    player.seek(Duration(milliseconds: next));
    _updatePosition();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final active = _scrub.active;
    final legacy = widget.legacy;
    final fullCover = legacy == LegacyLyricsLook.fullCover;
    final sleeve = widget.sleeve;
    final sleeveLyrics = widget.sleeveLyrics;
    final blossom =
        c.springChime &&
        legacy == null &&
        !sleeve &&
        !sleeveLyrics &&
        widget.gradient == null;
    final railHeight = widget.gradient != null || blossom
        ? (active ? 22.0 : 16.0)
        : sleeve
        ? 48.0
        : sleeveLyrics
        ? (active ? 4.0 : 2.0)
        : legacy == null
        ? (active ? 10.0 : 4.0)
        : 38.0;
    final rtl = sleeve && Directionality.of(context) == TextDirection.rtl;
    final mono = TextStyle(
      fontSize: fullCover || sleeveLyrics ? 11 : 12,
      fontWeight: fullCover || sleeve || sleeveLyrics
          ? FontWeight.w400
          : FontWeight.w500,
      color: fullCover
          ? c.fg.withValues(alpha: .82)
          : sleeve
          ? c.fg
          : blossom
          ? c.fg2
          : c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      children: [
        ValueListenableBuilder(
          valueListenable: _seconds,
          builder: (context, seconds, rail) {
            final current = seconds.$1,
                total = widget.player.duration.inSeconds;
            String label(int second) =>
                formatDuration(Duration(seconds: second.clamp(0, total)));
            return Semantics(
              slider: true,
              label: context.l10n.playbackProgressControl,
              value: context.l10n.playbackProgressTimes(
                label(current),
                label(total),
              ),
              increasedValue: current < total ? label(current + 10) : null,
              decreasedValue: current > 0 ? label(current - 10) : null,
              onIncrease: current < total ? () => _seekBy(10) : null,
              onDecrease: current > 0 ? () => _seekBy(-10) : null,
              child: rail,
            );
          },
          child: LayoutBuilder(
            builder: (context, box) => SinglePointerGuard(
              onBegin: _scrub.press,
              onFinish: _scrub.release,
              onAbort: _cancel,
              child: GestureDetector(
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (d) =>
                    _begin(d.localPosition, box.maxWidth),
                onHorizontalDragUpdate: (d) =>
                    _move(d.localPosition, box.maxWidth),
                onHorizontalDragEnd: (_) => _commit(),
                onHorizontalDragCancel: _scrub.cancelPreview,
                onTapDown: (d) => _begin(d.localPosition, box.maxWidth),
                onTapUp: (_) => _commit(),
                onTapCancel: _scrub.cancelPreview,
                child: SizedBox(
                  height: sleeve ? 48 : 44,
                  child: Center(
                    child: AnimatedContainer(
                      duration: Motion.of(context, Motion.fast),
                      curve: Motion.emphasized,
                      height: railHeight,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: Size(box.maxWidth, railHeight),
                          painter: _LinePainter(
                            fraction: _fraction,
                            gradient: blossom
                                ? LinearGradient(
                                    colors: [
                                      c.decor!.progress.$1,
                                      c.decor!.progress.$2,
                                    ],
                                  )
                                : widget.gradient,
                            blossom: blossom,
                            fill:
                                sleeve &&
                                    widget.player.duration <= Duration.zero
                                ? recordSleeveRail
                                : widget.color,
                            rail: sleeve
                                ? recordSleeveRail
                                : c.fg.withValues(alpha: .16),
                            legacy: legacy,
                            mark: c.accent,
                            sleeveFace: sleeve ? c.bg : null,
                            rtl: rtl,
                            engaged: active,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ValueListenableBuilder(
          valueListenable: _seconds,
          child: Expanded(child: Center(child: widget.center)),
          builder: (context, seconds, center) => Row(
            // 「全屏封面」的时间和进度条两端对齐。
            children: [
              if (fullCover) const SizedBox(width: 5),
              Text(
                formatDuration(Duration(seconds: seconds.$1)),
                style: active ? mono.copyWith(color: c.fg) : mono,
              ),
              center!,
              Text(
                legacy == null && !sleeveLyrics
                    ? '-${formatDuration(Duration(seconds: seconds.$2))}'
                    : formatDuration(widget.player.duration),
                style: mono,
              ),
              if (fullCover) const SizedBox(width: 5),
            ],
          ),
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.fraction,
    required this.fill,
    required this.rail,
    this.gradient,
    this.legacy,
    this.mark,
    this.blossom = false,
    this.engaged = false,
    this.sleeveFace,
    this.rtl = false,
  }) : super(repaint: fraction);
  final ValueNotifier<double> fraction;
  final Color fill, rail;
  final LinearGradient? gradient;
  final LegacyLyricsLook? legacy;

  /// 「字排海报」标尺上的播放头颜色。
  final Color? mark;
  final bool blossom, engaged;
  final Color? sleeveFace;
  final bool rtl;
  late final _railPaint = Paint()..color = rail;
  late final _fillPaint = Paint()..color = fill;
  Size? _shaderSize;

  @override
  void paint(Canvas canvas, Size size) {
    if (sleeveFace case final face?) {
      _paintSleeve(canvas, size, face);
      return;
    }
    if (legacy != null) {
      _paintLegacy(canvas, size);
      return;
    }
    if (gradient case final ramp?) {
      _paintGradient(canvas, size, ramp);
      return;
    }
    final r = Radius.circular(size.height / 2);
    canvas
      ..drawRRect(RRect.fromRectAndRadius(Offset.zero & size, r), _railPaint)
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, size.width * fraction.value, size.height),
          r,
        ),
        _fillPaint,
      );
  }

  void _paintGradient(Canvas canvas, Size size, LinearGradient ramp) {
    if (size.isEmpty) return;
    if (_shaderSize != size) {
      _fillPaint.shader = ramp.createShader(Offset.zero & size);
      _shaderSize = size;
    }
    final y = size.height / 2;
    final extent = (size.height - 10) / 2;
    final radius = Radius.circular(extent / 2);
    RRect segment(double end) => RRect.fromRectAndRadius(
      Rect.fromLTWH(0, y - extent / 2, end, extent),
      radius,
    );
    final x = size.width * fraction.value;
    canvas.drawRRect(segment(size.width), _railPaint);
    if (x > 0) canvas.drawRRect(segment(x), _fillPaint);
    final point = Offset(x, y);
    if (blossom) {
      final petal = Paint()..color = mark ?? fill;
      canvas.save();
      canvas.translate(point.dx, point.dy);
      canvas.rotate(fraction.value * math.pi * 2);
      for (var i = 0; i < 5; i++) {
        canvas.drawCircle(Offset(0, -y * .52), y * .46, petal);
        canvas.rotate(math.pi * 2 / 5);
      }
      canvas.drawCircle(
        Offset.zero,
        y * .28,
        petal..color = const Color(0xffffd393),
      );
      canvas.restore();
      return;
    }
    canvas.drawCircle(point, y - 1, Paint()..color = const Color(0x35ffffff));
    canvas.drawCircle(point, y - 4, Paint()..color = Colors.white);
  }

  void _paintSleeve(Canvas canvas, Size size, Color face) {
    final inset = _sleeveInset(size.width);
    final y = size.height / 2;
    final x = inset + (size.width - inset * 2) * fraction.value;
    final start = Offset(rtl ? size.width - inset : inset, y);
    final end = Offset(rtl ? inset : size.width - inset, y);
    final thumb = Offset(rtl ? size.width - x : x, y);
    final brush = Paint()..strokeCap = StrokeCap.round;
    canvas.drawLine(
      start,
      end,
      brush
        ..strokeWidth = 4
        ..color = rail,
    );
    if (fraction.value > 0) {
      canvas.drawLine(
        start,
        thumb,
        brush
          ..strokeWidth = 6
          ..color = fill,
      );
    }
    final radius = engaged ? 11.0 : 9.0;
    if (engaged) {
      canvas.drawCircle(
        thumb,
        radius + 3,
        brush..color = fill.withValues(alpha: .12),
      );
    }
    canvas.drawCircle(
      thumb + const Offset(0, 1),
      radius,
      brush..color = const Color(0x1F000000),
    );
    canvas.drawCircle(thumb, radius, brush..color = fill);
    canvas.drawCircle(thumb, radius - 3, brush..color = face);
  }

  void _paintLegacy(Canvas canvas, Size size) {
    final y = size.height / 2;
    final style = legacy!;
    if (style == LegacyLyricsLook.typePoster) {
      _paintRuler(canvas, size);
      return;
    }
    if (style == LegacyLyricsLook.scrapbook) {
      paintScrapbookRail(
        canvas,
        size,
        fraction: fraction.value,
        ink: fill,
        pin: mark ?? fill,
        engaged: engaged,
      );
      return;
    }
    const inset = 5.0;
    final end = size.width - inset;
    final x = inset + (end - inset) * fraction.value;
    final stroke = switch (style) {
      LegacyLyricsLook.fullCover => 2.0,
      LegacyLyricsLook.grooveSpiral => 3.0,
      _ => 4.0,
    };
    final brush = Paint()
      ..strokeWidth = stroke
      ..color = rail
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(inset, y), Offset(end, y), brush);
    brush.color = fill;
    if (x > inset) canvas.drawLine(Offset(inset, y), Offset(x, y), brush);
    if (engaged && style != LegacyLyricsLook.fullCover) {
      canvas.drawCircle(Offset(x, y), 7, brush);
    }
  }

  /// 刻度尺：上沿一排刻度，每六格一根长刻度；已播部分是一条墨色实条，播放头一根专色竖线。
  void _paintRuler(Canvas canvas, Size size) {
    const band = 14.0;
    final top = (size.height - band) / 2;
    final x = size.width * fraction.value;
    final tick = Paint()
      ..color = fill.withValues(alpha: .45)
      ..strokeWidth = 1;
    const count = 48;
    for (var i = 0; i <= count; i++) {
      final tx = (size.width - 1) * i / count + .5;
      final major = i % 6 == 0;
      tick.color = fill.withValues(alpha: major ? .8 : .45);
      canvas.drawLine(
        Offset(tx, top),
        Offset(tx, top + (major ? 11 : 6)),
        tick,
      );
    }
    if (x > 0) {
      canvas.drawRect(Rect.fromLTWH(0, top, x, band), _fillPaint);
    }
    final head = engaged ? 4.0 : 3.0;
    canvas.drawRect(
      Rect.fromLTWH(
        (x - head / 2).clamp(0, size.width - head),
        top - 5,
        head,
        band + 10,
      ),
      Paint()..color = mark ?? fill,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.blossom != blossom ||
      old.gradient != gradient ||
      old.mark != mark ||
      old.fraction != fraction ||
      old.fill != fill ||
      old.rail != rail ||
      old.sleeveFace != sleeveFace ||
      old.rtl != rtl ||
      old.legacy != legacy ||
      old.engaged != engaged;
}

double _sleeveInset(double width) => width < 48 ? width / 4 : 12;
