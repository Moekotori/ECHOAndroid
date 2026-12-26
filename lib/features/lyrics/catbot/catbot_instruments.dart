import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../design/echo_haptics.dart';
import '../../../design/single_pointer_guard.dart';
import 'catbot_frame.dart';
import 'catbot_tone.dart';

/// 横向频谱：对数频率轴上的 LED 分段柱。底下铺一层淡色空格（过载区带一点强调色），
/// 亮格越往上越实，过载区换强调色；峰值格停顿后加速落下。下方是频率刻度。
class CatbotSpectrum extends StatelessWidget {
  const CatbotSpectrum({
    super.key,
    required this.frame,
    required this.tone,
    this.height = 52,
  });

  final CatbotFrame frame;
  final CatbotTone tone;
  final double height;

  static const _axis = [
    (20.0, '20'),
    (100.0, '100'),
    (500.0, '500'),
    (2000.0, '2K'),
    (5000.0, '5K'),
    (20000.0, '20K'),
  ];

  static double offset(double hz) => math.log(hz / 20) / math.log(1200);

  @override
  Widget build(BuildContext context) {
    final label = catbotText(8.5, tone.p(.5), spacing: .3);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _SpectrumGrid(tone),
              foregroundPainter: _SpectrumPainter(frame, tone),
            ),
          ),
        ),
        const SizedBox(height: 5),
        SizedBox(
          height: 11,
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              clipBehavior: Clip.none,
              children: [
                for (final (hz, text) in _axis)
                  Positioned(
                    left: (offset(hz) * box.maxWidth - 16).clamp(
                      0,
                      box.maxWidth - 32,
                    ),
                    width: 32,
                    child: Text(
                      text,
                      style: label,
                      textAlign: hz == 20
                          ? TextAlign.left
                          : hz == 20000
                          ? TextAlign.right
                          : TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 分段柱的几何：柱宽、格高与行数，静态底格和动态亮格共用。
class _Cells {
  _Cells(Size size) : w = size.width, h = size.height {
    step = w / CatbotFrame.barCount;
    bar = math.max(1.5, step * .68);
    rows = math.max(4, (h / 3.8).floor());
    pitch = h / rows;
    cell = pitch * .6;
    radius = Radius.circular(math.min(.9, cell / 2));
  }

  final double w, h;
  late final double step, bar, pitch, cell;
  late final Radius radius;
  late final int rows;

  /// 最上面这几行是强调色的「过载区」。
  int get hot => math.max(2, (rows * .22).round());

  /// 第 [row] 格（自下而上，从 0 起）的上沿。
  double top(int row) => h - (row + 1) * pitch + (pitch - cell);

  RRect at(int column, int row) => RRect.fromRectAndRadius(
    Rect.fromLTWH(column * step, top(row), bar, cell),
    radius,
  );
}

class _SpectrumGrid extends CustomPainter {
  const _SpectrumGrid(this.tone);

  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final g = _Cells(size);
    final ghost = Paint()..color = tone.i(tone.dark ? .06 : .045);
    final warm = Paint()..color = tone.a(tone.dark ? .1 : .12);
    for (var i = 0; i < CatbotFrame.barCount; i++) {
      for (var r = 0; r < g.rows; r++) {
        canvas.drawRRect(g.at(i, r), r >= g.rows - g.hot ? warm : ghost);
      }
    }
    final tick = Paint()..color = tone.i(.22);
    canvas.drawRect(Rect.fromLTWH(0, size.height + 1.5, size.width, .8), tick);
    for (final (hz, _) in CatbotSpectrum._axis) {
      final x = (CatbotSpectrum.offset(hz) * size.width).clamp(
        0.0,
        size.width - .8,
      );
      canvas.drawRect(Rect.fromLTWH(x, size.height + 1.5, .8, 3), tick);
    }
  }

  @override
  bool shouldRepaint(_SpectrumGrid old) => old.tone != tone;
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.frame, this.tone) : super(repaint: frame);

  final CatbotFrame frame;
  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final g = _Cells(size);
    final rows = g.rows;
    final hot = rows - g.hot;
    // 底部淡、往上渐实，过载区一律强调色；不在两色之间插值，免得混出脏色。
    final fills = [
      for (var r = 0; r < rows; r++)
        r >= hot
            ? tone.accent
            : tone.p(.4 + .6 * math.pow(r / math.max(1, hot - 1), 1.1)),
    ];
    final paint = Paint();
    for (var i = 0; i < CatbotFrame.barCount; i++) {
      final level = frame.bars[i] * rows;
      final full = level.floor();
      for (var r = 0; r < math.min(full, rows); r++) {
        paint.color = fills[r];
        canvas.drawRRect(g.at(i, r), paint);
      }
      // 最上面那格按小数部分淡入，柱子升降不再一格一格跳。
      final frac = level - full;
      if (full < rows && frac > .04) {
        paint.color = fills[full].withValues(alpha: fills[full].a * frac);
        canvas.drawRRect(g.at(i, full), paint);
      }
      // 峰值保持：最高到过的那一格点成强调色，柱子落下后还悬一会儿。
      final peak = frame.peaks[i] * rows;
      final row = peak.ceil() - 1;
      if (peak > .5 && row > full && row < rows) {
        paint.color = tone.accent;
        canvas.drawRRect(g.at(i, row), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter old) => old.tone != tone;
}

/// 整首波形，已播部分加深；上方一行是分钟刻度和跟着游标走的时间牌。
/// 点按或横向拖动定位，拖动时只预览，松手才跳转。
class CatbotWaveform extends StatelessWidget {
  const CatbotWaveform({
    super.key,
    required this.frame,
    required this.tone,
    required this.onSeek,
    this.height = 30,
  });

  final CatbotFrame frame;
  final CatbotTone tone;
  final ValueChanged<Duration>? onSeek;
  final double height;

  static const _badge = 50.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      double at(double dx) => (dx / w).clamp(0.0, 1.0);
      void begin(double dx) => frame.beginScrub(at(dx));
      void drag(double dx) => frame.moveScrub(at(dx));

      void release() {
        if (frame.endScrub() case final to?) {
          EchoHaptics.selectionClick(context);
          onSeek?.call(to);
        }
      }

      return SinglePointerGuard(
        onBegin: frame.pressScrub,
        onAbort: frame.cancelScrub,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: onSeek == null ? null : (d) => begin(d.localPosition.dx),
          onTapUp: onSeek == null ? null : (_) => release(),
          onTapCancel: frame.cancelPreview,
          onHorizontalDragStart: onSeek == null
              ? null
              : (d) => begin(d.localPosition.dx),
          onHorizontalDragUpdate: onSeek == null
              ? null
              : (d) => drag(d.localPosition.dx),
          onHorizontalDragEnd: onSeek == null ? null : (_) => release(),
          onHorizontalDragCancel: frame.cancelPreview,
          child: ListenableBuilder(
            listenable: frame,
            builder: (context, _) {
              final p = frame.progress;
              final x = (w * p - _badge / 2).clamp(0.0, w - _badge);
              final d = frame.duration;
              final ticks = (d.inSeconds / 60).floor().clamp(1, 8);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 15,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (d > Duration.zero)
                          for (var i = 0; i <= ticks; i++)
                            if (_tickX(w, i / ticks) case final tx
                                when tx + 44 < x || tx > x + _badge + 4)
                              Positioned(
                                left: tx,
                                width: 40,
                                top: 2,
                                child: Text(
                                  catbotShortClock(d * (i / ticks)),
                                  textAlign: TextAlign.center,
                                  style: catbotText(8.5, tone.p(.52)),
                                ),
                              ),
                        Positioned(
                          left: x,
                          width: _badge,
                          top: 0,
                          bottom: 0,
                          child: ColoredBox(
                            color: tone.accent,
                            child: Center(
                              child: Text(
                                catbotClock(frame.shown),
                                style: catbotText(
                                  9,
                                  tone.onAccent,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // 时间牌下的小三角，指向游标。
                        Positioned(
                          left: w * p - 3.5,
                          top: 15,
                          width: 7,
                          height: 3.5,
                          child: CustomPaint(painter: _Pointer(tone.accent)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: height,
                    child: CustomPaint(
                      painter: _WavePainter(frame.signal.waveform, p, tone),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
  );

  static double _tickX(double w, double f) => (w * f - 20).clamp(0.0, w - 40);
}

class _Pointer extends CustomPainter {
  const _Pointer(this.color);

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
  bool shouldRepaint(_Pointer old) => old.color != color;
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.peaks, this.progress, this.tone);

  final List<double> peaks;
  final double progress;
  final CatbotTone tone;

  /// 上半是峰值，下半是淡一些、矮一些的倒影，中间留一道细缝。
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final mid = h * .62;
    final played = w * progress;
    if (peaks.isEmpty) {
      // 还没有整首波形：退成一道进度线，照样能点按和拖动定位。
      canvas.drawRect(
        Rect.fromLTWH(0, mid - .5, w, 1),
        Paint()..color = tone.i(.14),
      );
      canvas.drawRect(
        Rect.fromLTWH(0, mid - 1, played, 2),
        Paint()..color = tone.p(.8),
      );
    } else {
      final count = math.min(peaks.length, (w / 3).floor());
      final step = w / count;
      final bw = math.max(1.2, step * .58);
      final column = Float64List(count);
      for (var i = 0; i < count; i++) {
        final from = i * peaks.length ~/ count;
        final to = math.max(from + 1, (i + 1) * peaks.length ~/ count);
        var peak = 0.0;
        for (var j = from; j < to; j++) {
          peak = math.max(peak, peaks[j]);
        }
        column[i] = peak;
      }
      final paint = Paint();
      for (var i = 0; i < count; i++) {
        // 与左右各取一点平均，轮廓连贯，不像条形码。
        final a = column[math.max(0, i - 1)],
            b = column[math.min(count - 1, i + 1)];
        final v = column[i] * .6 + (a + b) * .2;
        if (v <= 0) continue;
        final x = i * step + (step - bw) / 2;
        final on = x + bw / 2 <= played;
        final up = math.max(1.2, v * (mid - 1.5));
        final down = math.max(.8, v * (h - mid - 1.5) * .9);
        final radius = Radius.circular(bw / 2);
        paint.color = tone.p(on ? .86 : .22);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, mid - .75 - up, bw, up),
            radius,
          ),
          paint,
        );
        paint.color = tone.p(on ? .34 : .1);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, mid + .75, bw, down),
            radius,
          ),
          paint,
        );
      }
    }
    canvas.drawRect(
      Rect.fromLTWH(played - .9, -4, 1.8, h + 4),
      Paint()..color = tone.accent,
    );
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.progress != progress || old.peaks != peaks || old.tone != tone;
}
