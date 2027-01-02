import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/single_pointer_guard.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../settings/settings_controller.dart';
import 'metro_route.dart';

/// 地铁线路页的配色：站牌一样的纸色底、深色字，线路色取自封面色相。
@immutable
class MetroTone {
  const MetroTone({
    required this.dark,
    required this.paper,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.walked,
    required this.line,
  });

  factory MetroTone.of({required bool dark, required double hue}) => dark
      ? MetroTone(
          dark: true,
          paper: const Color(0xFF121113),
          ink: const Color(0xFFF3F0EB),
          ink2: const Color(0xFFB7B0B3),
          ink3: const Color(0xFF7E777B),
          walked: const Color(0xFF3B3739),
          line: HSLColor.fromAHSL(1, hue % 360, .7, .63).toColor(),
        )
      : MetroTone(
          dark: false,
          paper: const Color(0xFFF5F3EE),
          ink: const Color(0xFF1D1A1C),
          ink2: const Color(0xFF5F585B),
          ink3: const Color(0xFF9A9296),
          walked: const Color(0xFFDAD5CE),
          line: HSLColor.fromAHSL(1, hue % 360, .62, .46).toColor(),
        );

  final bool dark;
  final Color paper, ink, ink2, ink3, walked, line;
}

/// 站点编号启用等宽数字。
TextStyle metroMono(double size, Color color, {FontWeight? weight}) =>
    TextStyle(
      fontSize: size,
      color: color,
      fontWeight: weight ?? FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
      height: 1.2,
    );

/// 页面左右留白，站牌、歌词和线路条对齐到同一条边。
const _edge = 24.0;

/// 车厢里的乘客信息屏：上面是本站站牌，中间是歌词，底部一条横向线路图，
/// 列车从本站开往下一站，左右拖动列车定位。没有歌词时中间列出前方几站。
class MetroRouteView extends StatelessWidget {
  const MetroRouteView({
    super.key,
    required this.trip,
    required this.tone,
    required this.cover,
    required this.album,
    required this.lines,
    required this.clock,
    required this.fraction,
    required this.seconds,
    required this.dragging,
    required this.playing,
    required this.onPress,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onSeekBy,
    required this.onTransfer,
    required this.onSwipe,
    required this.onLike,
  });

  final MetroTrip trip;
  final MetroTone tone;
  final CoverArt cover;
  final String album;
  final List<LyricLine> lines;
  final LyricsClock clock;

  /// 本曲进度 0–1，列车的位置；拖动时是拖到的位置。
  final ValueListenable<double> fraction;

  /// 已播与剩余秒数，到站时间跟着它算。
  final ValueListenable<(int, int)> seconds;
  final bool dragging, playing;
  final VoidCallback onPress, onDragStart, onDragEnd, onDragCancel;
  final ValueChanged<double> onDrag;
  final ValueChanged<int> onSeekBy;
  final ValueChanged<MetroStation> onTransfer;

  /// 左右滑动本站换歌：true 为下一首。
  final ValueChanged<bool> onSwipe;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // 先给当前歌词和列车留位置。短屏、横屏或大字下，站牌用单行标题和小封面。
      final compact =
          box.maxHeight < 300 + MediaQuery.textScalerOf(context).scale(80);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SwipeStation(
            onSwipe: onSwipe,
            child: _StationSign(
              compact: compact,
              trip: trip,
              tone: tone,
              cover: cover,
              album: album,
              onLike: onLike,
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                _edge,
                compact ? 4 : 12,
                _edge,
                compact ? 4 : 8,
              ),
              child: lines.isNotEmpty
                  ? _LyricBoard(lines: lines, clock: clock, tone: tone)
                  : _AheadList(
                      trip: trip,
                      tone: tone,
                      seconds: seconds,
                      onTransfer: onTransfer,
                    ),
            ),
          ),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: _RouteStrip(
              trip: trip,
              tone: tone,
              fraction: fraction,
              seconds: seconds,
              dragging: dragging,
              playing: playing,
              onPress: onPress,
              onDragStart: onDragStart,
              onDrag: onDrag,
              onDragEnd: onDragEnd,
              onDragCancel: onDragCancel,
              onSeekBy: onSeekBy,
              onTransfer: onTransfer,
            ),
          ),
        ],
      );
    },
  );
}

/// 本站站牌：站点编号、站名（歌名）、歌手与专辑，右边是封面。双击封面收藏。
class _StationSign extends StatelessWidget {
  const _StationSign({
    required this.compact,
    required this.trip,
    required this.tone,
    required this.cover,
    required this.album,
    required this.onLike,
  });
  final bool compact;
  final MetroTrip trip;
  final MetroTone tone;
  final CoverArt cover;
  final String album;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = trip.current;
    final sub = [s.artist, album].where((e) => e.isNotEmpty).join('  ·  ');
    final edge = compact ? 18.0 : _edge;
    final coverSize = compact ? 68.0 : 92.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(edge, compact ? 6 : 18, edge, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _StationCode(number: trip.number, tone: tone),
                    const SizedBox(width: 10),
                    Flexible(
                      flex: 3,
                      child: Text(
                        l10n.metroThisStation,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: tone.line,
                        ),
                      ),
                    ),
                    if (trip.total > 1)
                      Flexible(
                        child: Text(
                          '  / ${trip.total}',
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          style: metroMono(11, tone.ink3),
                        ),
                      ),
                  ],
                ),
                SizedBox(height: compact ? 6 : 16),
                Text(
                  s.title.isEmpty ? l10n.unknownTrack : s.title,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 24 : 34,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.8,
                    color: tone.ink,
                  ),
                ),
                if (sub.isNotEmpty) ...[
                  SizedBox(height: compact ? 4 : 8),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 13 : 15,
                      height: 1.25,
                      color: tone.ink2,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          GestureDetector(
            onDoubleTap: onLike,
            child: Container(
              width: coverSize,
              height: coverSize,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Color.fromRGBO(0, 0, 0, tone.dark ? .4 : .12),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                    spreadRadius: -4,
                  ),
                ],
              ),
              child: CoverImage(cover, radius: 10, border: false),
            ),
          ),
        ],
      ),
    );
  }
}

/// 站点编号牌：线路色粗框的圆角方块，里面是两位编号，像站名牌上的那块。
class _StationCode extends StatelessWidget {
  const _StationCode({required this.number, required this.tone});
  final int number;
  final MetroTone tone;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 32),
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 4),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: tone.dark ? tone.paper : Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: tone.line, width: 3.5),
    ),
    child: Text(
      number.toString().padLeft(2, '0'),
      style: metroMono(13, tone.ink, weight: FontWeight.w700),
    ),
  );
}

/// 底部横向线路图：已过的站、本站、下一站和更远的两站排在一条线上，
/// 列车按本曲进度从本站开往下一站，走过的线变灰。左右拖动定位，点站点换乘。
class _RouteStrip extends StatelessWidget {
  const _RouteStrip({
    required this.trip,
    required this.tone,
    required this.fraction,
    required this.seconds,
    required this.dragging,
    required this.playing,
    required this.onPress,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onSeekBy,
    required this.onTransfer,
  });

  final MetroTrip trip;
  final MetroTone tone;
  final ValueListenable<double> fraction;
  final ValueListenable<(int, int)> seconds;
  final bool dragging, playing;
  final VoidCallback onPress, onDragStart, onDragEnd, onDragCancel;
  final ValueChanged<double> onDrag;
  final ValueChanged<int> onSeekBy;
  final ValueChanged<MetroStation> onTransfer;

  static const _height = 124.0, _lineY = 42.0;

  /// 各站在线路条内宽上的位置：本站和下一站之间留得最长，列车在这段里走。
  static const _current = .18, _next = .64;

  /// 站点编号：顺序与环线按队列位置往前后数，其余线路的站没有固定编号。
  String? _code(int offset) {
    final n = trip.number + offset;
    return switch (trip.line) {
      MetroLine.direct when n >= 1 && n <= trip.total => _two(n),
      MetroLine.loop when trip.total > 1 => _two((n - 1) % trip.total + 1),
      _ => null,
    };
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, box) {
        final inner = box.maxWidth - _edge * 2;
        double x(double f) => _edge + inner * f;
        final passed = trip.passed.length > 2
            ? trip.passed.sublist(trip.passed.length - 2)
            : trip.passed;
        final passedAt = [
          if (passed.length == 2) 0.0,
          if (passed.isNotEmpty) .08,
        ];
        final next = trip.next;
        final further = trip.ahead.skip(1).take(2).toList();
        final furtherAt = [.82, 1.0].take(further.length).toList();
        final direct = trip.line == MetroLine.direct;
        final open =
            trip.line == MetroLine.shuffle || trip.line == MetroLine.extension;
        // 顺序播放且后面没有更多站时，列出的最后一站就是终点。
        final endsShown = direct && trip.terminus == null;
        final tail = switch (trip.line) {
          _ when open => _Tail.dashed,
          MetroLine.direct when endsShown => _Tail.none,
          MetroLine.shuttle => _Tail.none,
          _ => _Tail.edge,
        };
        double at(double dx) =>
            ((dx - x(_current)) / (x(_next) - x(_current))).clamp(0.0, 1.0);
        final painter = _StripPainter(
          tone: tone,
          fraction: fraction,
          lineY: _lineY,
          passed: [for (final f in passedAt) x(f)],
          current: x(_current),
          next: x(_next),
          further: [for (final f in furtherAt) x(f)],
          nextIsEnd: next == null || (endsShown && further.isEmpty),
          lastIsEnd: endsShown && further.isNotEmpty,
          tail: tail,
          dragging: dragging,
          playing: playing,
          width: box.maxWidth,
        );
        // 站点编号挂在线路上方，列车的时间牌经过时让开。
        final codes = <(double, String, bool)>[
          for (final (i, f) in passedAt.indexed)
            if (_code(i - passedAt.length) case final c?) (x(f), c, false),
          if (next != null)
            if (_code(1) case final c?) (x(_next), c, true),
          for (final (i, f) in furtherAt.indexed)
            if (_code(i + 2) case final c?) (x(f), c, false),
        ];
        Widget stop(double cx, MetroStation s) => Positioned(
          left: cx - 20,
          top: _lineY - 20,
          width: 40,
          height: 40,
          child: Semantics(
            button: true,
            label: s.title,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                EchoHaptics.selectionClick(context);
                onTransfer(s);
              },
            ),
          ),
        );
        return ValueListenableBuilder<(int, int)>(
          valueListenable: seconds,
          builder: (context, sec, strip) => Semantics(
            slider: true,
            label: l10n.playbackProgressControl,
            value: l10n.playbackProgressTimes(
              formatDuration(Duration(seconds: sec.$1)),
              formatDuration(Duration(seconds: sec.$1 + sec.$2)),
            ),
            increasedValue: formatDuration(Duration(seconds: sec.$1 + 10)),
            decreasedValue: formatDuration(
              Duration(seconds: math.max(0, sec.$1 - 10)),
            ),
            onIncrease: () => onSeekBy(10),
            onDecrease: () => onSeekBy(-10),
            child: strip,
          ),
          child: SinglePointerGuard(
            onBegin: onPress,
            onAbort: onDragCancel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (d) {
                onDragStart();
                onDrag(at(d.localPosition.dx));
              },
              onHorizontalDragUpdate: (d) => onDrag(at(d.localPosition.dx)),
              onHorizontalDragEnd: (_) => onDragEnd(),
              onHorizontalDragCancel: onDragCancel,
              child: SizedBox(
                height: _height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: CustomPaint(painter: painter),
                      ),
                    ),
                    // 列车上方跟着走的时间牌，和让开它的站点编号。
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: Listenable.merge([fraction, seconds]),
                          builder: (context, _) {
                            final tx =
                                x(_current) +
                                (x(_next) - x(_current)) * fraction.value;
                            return Stack(
                              clipBehavior: Clip.none,
                              children: [
                                for (final (cx, code, lead) in codes)
                                  Positioned(
                                    left: cx - 16,
                                    width: 32,
                                    top: _lineY - 30,
                                    child: Opacity(
                                      opacity: (((cx - tx).abs() - 30) / 14)
                                          .clamp(0.0, 1.0),
                                      child: Text(
                                        code,
                                        textAlign: TextAlign.center,
                                        style: metroMono(
                                          10,
                                          lead ? tone.line : tone.ink3,
                                          weight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  left: tx - 40,
                                  width: 80,
                                  top: 0,
                                  child: Center(
                                    child: _TimeTag(
                                      text: formatDuration(
                                        Duration(seconds: seconds.value.$1),
                                      ),
                                      color: dragging ? tone.line : tone.ink,
                                      ink: tone.paper,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    for (final (i, s) in passed.indexed)
                      stop(x(passedAt[i]), s),
                    for (final (i, s) in further.indexed)
                      stop(x(furtherAt[i]), s),
                    Positioned(
                      left: x(_next) - 1.5,
                      right: 8,
                      top: _lineY + 16,
                      child: _NextLabel(
                        trip: trip,
                        tone: tone,
                        seconds: seconds,
                        playing: playing || dragging,
                        onTap: next == null ? null : () => onTransfer(next),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 线路条末端：画到屏幕边（还有更多站）、画成虚线（随机、延长）或就此结束。
enum _Tail { none, edge, dashed }

/// 列车上方的已播时间：深色小牌，底下一个尖角指着车。
class _TimeTag extends StatelessWidget {
  const _TimeTag({required this.text, required this.color, required this.ink});
  final String text;
  final Color color, ink;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        padding: const EdgeInsets.fromLTRB(7, 2, 7, 2),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text, style: metroMono(11, ink, weight: FontWeight.w700)),
      ),
      CustomPaint(size: const Size(8, 4), painter: _NotchPainter(color)),
    ],
  );
}

class _NotchPainter extends CustomPainter {
  const _NotchPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close(),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_NotchPainter old) => old.color != color;
}

/// 下一站的名字和到站时间，挂在下一站记号下方，左边一道线路色竖条接着站点。
class _NextLabel extends StatelessWidget {
  const _NextLabel({
    required this.trip,
    required this.tone,
    required this.seconds,
    required this.playing,
    this.onTap,
  });
  final MetroTrip trip;
  final MetroTone tone;
  final ValueListenable<(int, int)> seconds;
  final bool playing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final next = trip.next;
    final shuffle = trip.line == MetroLine.shuffle;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: tone.line, width: 3)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              next == null
                  ? l10n.retroMetroTerminus
                  : shuffle
                  ? l10n.metroSurpriseNext
                  : l10n.metroNextStation,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                height: 1.2,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
                color: tone.line,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              next?.title ?? l10n.metroEndOfLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                height: 1.2,
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: tone.ink,
              ),
            ),
            const SizedBox(height: 2),
            ValueListenableBuilder<(int, int)>(
              valueListenable: seconds,
              builder: (context, sec, _) => Text(
                playing
                    ? l10n.metroArrivesIn(
                        formatDuration(Duration(seconds: sec.$2)),
                      )
                    : l10n.metroHeld,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, height: 1.2, color: tone.ink3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StripPainter extends CustomPainter {
  _StripPainter({
    required this.tone,
    required this.fraction,
    required this.lineY,
    required this.passed,
    required this.current,
    required this.next,
    required this.further,
    required this.nextIsEnd,
    required this.lastIsEnd,
    required this.tail,
    required this.dragging,
    required this.playing,
    required this.width,
  }) : super(repaint: fraction);

  final MetroTone tone;
  final ValueListenable<double> fraction;
  final double lineY, current, next, width;
  final List<double> passed, further;
  final bool nextIsEnd, lastIsEnd, dragging, playing;
  final _Tail tail;

  /// 线路带的粗细，小站是嵌在带子里的纸色圆点。
  static const _band = 10.0, _half = _band / 2;

  /// 车身尺寸；拖动时拉长一点，像被提起来。
  double get _trainW => dragging ? 50 : 44;

  @override
  void paint(Canvas canvas, Size size) {
    final y = lineY;
    final train = current + (next - current) * fraction.value;
    final end = further.lastOrNull ?? next;
    // 身后的线：有已过的站时从屏幕边接进来。
    final from = passed.isEmpty ? current : -_band;
    _segment(canvas, from, train, Paint()..color = tone.walked);
    final ahead = Paint()..color = tone.line;
    _segment(canvas, train, end, ahead);
    switch (tail) {
      case _Tail.edge:
        canvas.drawRect(
          Rect.fromLTRB(end, y - _half, width + _band, y + _half),
          Paint()
            ..shader = LinearGradient(
              colors: [tone.line, tone.line.withValues(alpha: 0)],
            ).createShader(Rect.fromLTRB(end, y - _half, width, y + _half)),
        );
      case _Tail.dashed:
        // 还没排出来的站：越往前越淡的一串短段。
        final span = width - end;
        for (var x = end + 12; x < width - 2; x += 12) {
          final fade = 1 - (x - end) / span;
          _segment(
            canvas,
            x,
            x + 6,
            Paint()..color = tone.line.withValues(alpha: .2 + .45 * fade),
          );
        }
      case _Tail.none:
        break;
    }
    // 带子上缘一道细高光，让线路有一点立体感。
    canvas.drawLine(
      Offset(train, y - _half + 2),
      Offset(end - _half, y - _half + 2),
      Paint()
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: tone.dark ? .16 : .28),
    );
    _chevrons(canvas, train + _trainW / 2 + 8, next - 18, y);
    final paper = Paint()..color = tone.paper;
    for (final px in passed) {
      canvas.drawCircle(Offset(px, y), 3, paper);
    }
    // 本站：深色圆环，列车刚从这里开出。
    canvas
      ..drawCircle(Offset(current, y), 10.5, paper)
      ..drawCircle(
        Offset(current, y),
        8.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..color = tone.ink,
      );
    _nextStop(canvas, Offset(next, y));
    for (final (i, fx) in further.indexed) {
      if (lastIsEnd && i == further.length - 1) {
        _terminus(canvas, Offset(fx, y), 7);
      } else {
        canvas.drawCircle(Offset(fx, y), 3, paper);
      }
    }
    _train(canvas, Offset(train, y));
  }

  /// 一段圆头线路带。
  void _segment(Canvas canvas, double a, double b, Paint paint) {
    if (b <= a) return;
    canvas.drawRRect(
      RRect.fromLTRBR(
        a,
        lineY - _half,
        b,
        lineY + _half,
        const Radius.circular(_half),
      ),
      paint,
    );
  }

  /// 列车前方到下一站之间的行车方向箭头，钉在线路上，车开过去就被吞掉。
  void _chevrons(Canvas canvas, double from, double to, double y) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = tone.paper.withValues(alpha: .8);
    // 按固定间隔对齐到本站，箭头位置不随列车移动。
    const gap = 11.0;
    var x = current + ((from - current) / gap).ceil() * gap;
    for (; x <= to; x += gap) {
      canvas.drawPath(
        Path()
          ..moveTo(x - 1.6, y - 2.6)
          ..lineTo(x + 1.2, y)
          ..lineTo(x - 1.6, y + 2.6),
        paint,
      );
    }
  }

  /// 下一站：线路色粗环，外面一圈淡淡的光晕，正在开往这里。
  void _nextStop(Canvas canvas, Offset c) {
    if (nextIsEnd) {
      _terminus(canvas, c, 10);
      return;
    }
    canvas
      ..drawCircle(
        c,
        18,
        Paint()..color = tone.line.withValues(alpha: playing ? .16 : .1),
      )
      ..drawCircle(c, 13, Paint()..color = tone.paper)
      ..drawCircle(
        c,
        10,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = tone.line,
      )
      ..drawCircle(c, 3.5, Paint()..color = tone.line);
  }

  /// 终点站：纸色圆心的双圈。
  void _terminus(Canvas canvas, Offset c, double r) {
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = tone.line;
    canvas
      ..drawCircle(c, r + 7, Paint()..color = tone.paper)
      ..drawCircle(c, r + 5, ring..strokeWidth = 2)
      ..drawCircle(c, r, ring..strokeWidth = 3.5);
  }

  /// 车身侧影：车尾方、车头圆，深色车体，底下一道线路色腰带，
  /// 两扇侧窗加一块前窗，车头一盏灯；外圈描纸色把它和线分开。
  void _train(Canvas canvas, Offset c) {
    final w = _trainW;
    const h = 20.0;
    final body = RRect.fromRectAndCorners(
      Rect.fromCenter(center: c, width: w, height: h),
      topLeft: const Radius.circular(5),
      bottomLeft: const Radius.circular(5),
      topRight: const Radius.circular(12),
      bottomRight: const Radius.circular(6),
    );
    if (dragging) {
      canvas.drawCircle(
        c,
        30,
        Paint()..color = tone.line.withValues(alpha: .14),
      );
    }
    canvas
      ..drawRRect(
        body.shift(const Offset(0, 3)),
        Paint()
          ..color = Colors.black.withValues(alpha: tone.dark ? .45 : .18)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..drawRRect(body.inflate(2.5), Paint()..color = tone.paper)
      ..drawRRect(body, Paint()..color = tone.ink)
      ..save()
      ..clipRRect(body)
      ..drawRect(
        Rect.fromLTRB(body.left, body.bottom - 5, body.right, body.bottom - 2),
        Paint()..color = tone.line,
      )
      ..restore();
    final glass = Paint()..color = tone.paper.withValues(alpha: .9);
    final top = c.dy - 6.5;
    for (var i = 0; i < 2; i++) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          body.left + 5 + i * 10,
          top,
          body.left + 12 + i * 10,
          top + 6,
          const Radius.circular(1.5),
        ),
        glass,
      );
    }
    canvas
      ..drawRRect(
        RRect.fromLTRBAndCorners(
          body.right - 13,
          top,
          body.right - 4,
          top + 6,
          topLeft: const Radius.circular(1.5),
          bottomLeft: const Radius.circular(1.5),
          topRight: const Radius.circular(5),
          bottomRight: const Radius.circular(1.5),
        ),
        glass,
      )
      ..drawCircle(
        Offset(body.right - 3.5, c.dy + 2.5),
        1.6,
        Paint()..color = const Color(0xFFFFE6A0),
      );
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      old.tone != tone ||
      old.fraction != fraction ||
      old.current != current ||
      old.next != next ||
      old.width != width ||
      old.dragging != dragging ||
      old.playing != playing ||
      old.tail != tail ||
      old.nextIsEnd != nextIsEnd ||
      old.lastIsEnd != lastIsEnd ||
      !listEquals(old.passed, passed) ||
      !listEquals(old.further, further);
}

/// 没有歌词时，中间列出前方几站和各自的到站时间，点一站换乘。
class _AheadList extends StatelessWidget {
  const _AheadList({
    required this.trip,
    required this.tone,
    required this.seconds,
    required this.onTransfer,
  });
  final MetroTrip trip;
  final MetroTone tone;
  final ValueListenable<(int, int)> seconds;
  final ValueChanged<MetroStation> onTransfer;

  @override
  Widget build(BuildContext context) {
    final ahead = trip.ahead.take(5).toList();
    if (ahead.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final fit = (box.maxHeight / 44).floor().clamp(0, ahead.length);
        return ValueListenableBuilder<(int, int)>(
          valueListenable: seconds,
          builder: (context, sec, _) {
            final etas = <Duration>[];
            var eta = Duration(seconds: sec.$2);
            for (final s in ahead) {
              etas.add(eta);
              eta += s.duration;
            }
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, s) in ahead.take(fit).indexed) ...[
                  Pressable(
                    scale: .98,
                    semanticLabel: s.title,
                    onTap: () => onTransfer(s),
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: i == 0 ? 20 : 16,
                                fontWeight: i == 0
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i == 0 ? tone.ink : tone.ink2,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              s.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: tone.ink3),
                            ),
                          ),
                          Text(
                            '+${formatDuration(etas[i])}',
                            style: metroMono(12, tone.ink3),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

/// 本站左右滑动换歌：站名和封面跟手移动并淡出，过了阈值松手就换，否则弹回。
class _SwipeStation extends StatefulWidget {
  const _SwipeStation({required this.onSwipe, required this.child});
  final ValueChanged<bool> onSwipe;
  final Widget child;

  @override
  State<_SwipeStation> createState() => _SwipeStationState();
}

class _SwipeStationState extends State<_SwipeStation>
    with SingleTickerProviderStateMixin {
  late final _dx = AnimationController.unbounded(vsync: this);
  bool _cancelled = false;

  @override
  void dispose() {
    _dx.dispose();
    super.dispose();
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final x = _dx.value;
    if (!_cancelled && (x.abs() > 72 || v.abs() > 600)) {
      widget.onSwipe((x.abs() > 72 ? x : v) < 0);
    }
    _settle();
  }

  void _settle() {
    _dx.animateTo(
      0,
      duration: Motion.of(context, const Duration(milliseconds: 360)),
      curve: Motion.springOf(context),
    );
  }

  @override
  Widget build(BuildContext context) => SinglePointerGuard(
    onBegin: () => _cancelled = false,
    onAbort: () {
      _cancelled = true;
      _settle();
    },
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      // 从按下处起算位移，越过拖动阈值前的那段也算进去，快速一划不会只剩甩动速度可判。
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (_) => _dx.value = 0,
      onHorizontalDragUpdate: (d) {
        if (!_cancelled) {
          _dx.value += d.delta.dx * (_dx.value.abs() > 72 ? .35 : .8);
        }
      },
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _settle,
      child: AnimatedBuilder(
        animation: _dx,
        builder: (context, child) {
          final x = _dx.value;
          return Opacity(
            opacity: (1 - x.abs() / 260).clamp(.35, 1.0),
            child: Transform.translate(offset: Offset(x, 0), child: child),
          );
        },
        child: widget.child,
      ),
    ),
  );
}

/// 车厢里的显示屏：当前句放大，上方淡出上一句，下方按空间列出接下来几句；换句时整块上浮淡入。
class _LyricBoard extends StatelessWidget {
  const _LyricBoard({
    required this.lines,
    required this.clock,
    required this.tone,
  });
  final List<LyricLine> lines;
  final LyricsClock clock;
  final MetroTone tone;

  /// 当前句与其余各句的字号；其余每句约占一行高。
  static const _otherSize = 16.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ValueListenableBuilder<int>(
      valueListenable: clock,
      builder: (context, i, _) {
        final at = i.clamp(0, lines.length - 1);
        final line = lines[at];
        final settings = SettingsScope.maybeOf(context);
        final secondary = line.companions(
          showPronunciation: settings?.flag('lyricsPronunciation') == true,
          showTranslation: settings?.flag('translation') == true,
          language: settings?.text('lyricsTranslationLanguage') ?? '',
        );
        // 按实际字号分配行数。空间不足时先保留当前句，再排注音、翻译和相邻歌词。
        final scaler = MediaQuery.textScalerOf(context);
        final currentSize = box.maxHeight < 100 ? 20.0 : 25.0;
        final lineHeight = (scaler.scale(currentSize) * 1.3).ceil() + 1;
        final captionHeight = (scaler.scale(14) * 1.25).ceil() + 5;
        final otherHeight = (scaler.scale(_otherSize) * 1.4).ceil() + 13;
        final available = box.maxHeight - 12;
        if (available < lineHeight) {
          return FittedBox(
            alignment: Alignment.centerLeft,
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: box.maxWidth,
              child: Text(
                line.text.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: currentSize,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: tone.ink,
                ),
              ),
            ),
          );
        }
        final captions = ((available - lineHeight) / captionHeight)
            .floor()
            .clamp(0, secondary.length);
        final room = available - captions * captionHeight;
        final rows = room >= lineHeight * 2 ? 2 : 1;
        final others = ((room - rows * lineHeight) / otherHeight).floor();
        final before = others > 3 && at > 0 ? 1 : 0;
        final after = (others - before).clamp(0, 4);
        Widget other(int j, double alpha) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            lines[j].text.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: _otherSize,
              height: 1.4,
              fontWeight: FontWeight.w500,
              color: tone.ink3.withValues(alpha: alpha),
            ),
          ),
        );
        return ClipRect(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 520)),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, .12),
                  end: Offset.zero,
                ).animate(anim),
                child: child,
              ),
            ),
            child: Column(
              key: ValueKey(at),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var j = at - before; j < at; j++) other(j, .5),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    line.text.trim(),
                    maxLines: rows,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: currentSize,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.3,
                      color: tone.ink,
                    ),
                  ),
                ),
                for (final text in secondary.take(captions))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.25,
                        color: tone.ink2,
                      ),
                    ),
                  ),
                for (var j = at + 1; j <= at + after && j < lines.length; j++)
                  other(j, j == at + 1 ? 1 : .65),
              ],
            ),
          ),
        );
      },
    ),
  );
}
