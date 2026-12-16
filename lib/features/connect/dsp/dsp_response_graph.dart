import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../../../l10n/localization.dart';

const dspScopeInk = Color(0xFFF3F0FC);
const dspScopeMuted = Color(0xFFB3AFC8);
const dspScopeLavender = Color(0xFFC5B5FE);
const dspScopePeach = Color(0xFFFFBD97);

class DspResponseGraph extends StatelessWidget {
  const DspResponseGraph({
    super.key,
    required this.state,
    required this.band,
    required this.onSelect,
  });

  final LinkDspState state;
  final int band;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: context.l10n.pcDspCurveLabel,
      child: SizedBox(
        height: 169,
        // 改增益、频点或预设时曲线从旧形状平滑变到新形状，不跳。
        child: TweenAnimationBuilder<_Curve>(
          tween: _CurveTween(end: _Curve(state.responseDb)),
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          builder: (context, response, _) => LayoutBuilder(
            builder: (context, constraints) {
              final painter = _ResponsePainter(state, band, response.points);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (event) {
                  final area = painter.plot(
                    Size(constraints.maxWidth, constraints.maxHeight),
                  );
                  if (!area.inflate(6).contains(event.localPosition) ||
                      state.bands.isEmpty) {
                    return;
                  }
                  var nearest = 0;
                  var distance = double.infinity;
                  for (var i = 0; i < state.bands.length; i++) {
                    final node = painter.position(area, state.bands[i]);
                    final dx = node.dx - event.localPosition.dx;
                    final dy = (node.dy - event.localPosition.dy) * .35;
                    final candidate = dx * dx + dy * dy;
                    if (candidate < distance) {
                      nearest = i;
                      distance = candidate;
                    }
                  }
                  onSelect(nearest);
                },
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: painter,
                    child: const SizedBox.expand(),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 按内容比较的响应曲线采样，同样的曲线重建时不重播动画。
@immutable
class _Curve {
  const _Curve(this.points);
  final List<double> points;

  @override
  bool operator ==(Object other) =>
      other is _Curve && listEquals(other.points, points);

  @override
  int get hashCode => Object.hashAll(points);
}

/// 逐点插值；采样数变了没法对应，直接换成新曲线。
class _CurveTween extends Tween<_Curve> {
  _CurveTween({super.end});

  @override
  _Curve lerp(double t) {
    final from = begin, to = end!;
    if (from == null || from.points.length != to.points.length) return to;
    return _Curve([
      for (var i = 0; i < to.points.length; i++)
        from.points[i] + (to.points[i] - from.points[i]) * t,
    ]);
  }
}

class _ResponsePainter extends CustomPainter {
  _ResponsePainter(this.state, this.selected, this.response);

  final LinkDspState state;
  final int selected;
  final List<double> response;
  static const _grid = Color(0xFF37394E);
  static const _zero = Color(0xFF56576F);
  static const _labels = Color(0xFFB3AFC8);

  Rect plot(Size size) =>
      Rect.fromLTRB(29, 9, size.width - 13, size.height - 20);
  double _x(double hz) => math.log(hz.clamp(20, 20000) / 20) / math.log(1000);
  double _y(Rect plot, double db) =>
      plot.top + (12 - db.clamp(-18, 12)) / 30 * plot.height;

  Offset position(Rect plot, LinkDspBand band) => Offset(
    plot.left + _x(band.frequencyHz) * plot.width,
    _y(plot, band.gainDb),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final area = plot(size);
    if (area.width <= 0) return;
    for (final db in [12, 6, 0, -6, -12, -18]) {
      final y = _y(area, db.toDouble());
      canvas.drawLine(
        Offset(area.left, y),
        Offset(area.right, y),
        Paint()..color = db == 0 ? _zero : _grid,
      );
      if (db % 12 == 0 || db == -18) {
        _text(canvas, db > 0 ? '+$db' : '$db', Offset(0, y - 6));
      }
    }
    for (final (hz, label) in const [
      (20.0, '20'),
      (100.0, '100'),
      (1000.0, '1k'),
      (10000.0, '10k'),
      (20000.0, '20k'),
    ]) {
      final x = area.left + _x(hz) * area.width;
      canvas.drawLine(
        Offset(x, area.top),
        Offset(x, area.bottom),
        Paint()..color = _grid,
      );
      _text(canvas, label, Offset(x, area.bottom + 7), centered: true);
    }
    if (response.length > 1) {
      final color =
          state.equalizerEnabled &&
              !state.bypassed &&
              !state.bitPerfect &&
              !state.comparing &&
              state.route != LinkDspRoute.direct &&
              state.route != LinkDspRoute.external
          ? dspScopeLavender
          : dspScopeMuted;
      final curve = Path();
      for (var i = 0; i < response.length; i++) {
        final x = area.left + i / (response.length - 1) * area.width;
        final y = _y(area, response[i]);
        i == 0 ? curve.moveTo(x, y) : curve.lineTo(x, y);
      }
      final fill = Path.from(curve)
        ..lineTo(area.right, _y(area, 0))
        ..lineTo(area.left, _y(area, 0))
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: .28),
              color.withValues(alpha: .06),
            ],
          ).createShader(area),
      );
      canvas.drawPath(
        curve,
        Paint()
          ..color = color
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }
    for (var i = 0; i < state.bands.length; i++) {
      final band = state.bands[i];
      if (i == selected ||
          !band.enabled ||
          (band.gainDb.abs() < .05 && band.filterType == 'peaking')) {
        continue;
      }
      canvas.drawCircle(
        position(area, band),
        3,
        Paint()..color = dspScopeLavender,
      );
    }
    if (selected >= 0 && selected < state.bands.length) {
      final node = position(area, state.bands[selected]);
      canvas.drawLine(
        Offset(node.dx, area.top),
        Offset(node.dx, area.bottom),
        Paint()..color = dspScopePeach.withValues(alpha: .35),
      );
      canvas.drawCircle(
        node,
        10,
        Paint()..color = dspScopePeach.withValues(alpha: .19),
      );
      canvas.drawCircle(node, 4.5, Paint()..color = dspScopePeach);
    }
  }

  void _text(
    Canvas canvas,
    String label,
    Offset offset, {
    bool centered = false,
  }) {
    final caption = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: _labels,
          fontSize: 9,
          fontFamily: 'EchoMono',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    caption.paint(
      canvas,
      centered ? offset.translate(-caption.width / 2, 0) : offset,
    );
    caption.dispose();
  }

  @override
  bool shouldRepaint(_ResponsePainter old) =>
      old.state != state ||
      old.selected != selected ||
      !identical(old.response, response);
}
