import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'terminal_tone.dart';

/// 欢迎框里的方块猫：播放时随拍点头、摇尾巴、冒音符，暂停时打盹，点一下会呼噜。
/// 移植自 PC 端 `terminal_code/cat.rs`，网格与姿势保持一致。
enum TerminalMood { ready, listening, napping }

class TerminalCat extends StatelessWidget {
  const TerminalCat({
    super.key,
    required this.width,
    required this.mood,
    required this.phase,
    required this.pet,
    required this.tone,
  });

  final double width;
  final TerminalMood mood;

  /// 动效时钟（秒），只在播放时走。
  final ValueListenable<double> phase;

  /// 上次被摸到现在的秒数；不在呼噜时为 null。
  final ValueListenable<double?> pet;
  final TerminalTone tone;

  static const petSeconds = 1.6;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size(width, width * _rows / _columns),
      painter: _CatPainter(mood, phase, pet, tone),
    ),
  );
}

const _columns = 15.0, _rows = 9.0;
const _sprite = [
  '',
  '',
  '...#......#',
  '..##......##',
  '..##########',
  '..##########',
  '..##########',
  '..##########',
  '...#.#....#.#',
];
const _tail = [
  [(12.0, 7.0), (13.0, 6.0), (13.0, 5.0), (13.0, 4.0)],
  [(12.0, 7.0), (13.0, 7.0), (14.0, 6.0), (14.0, 5.0)],
];
const _eyes = [4.0, 9.0];
const _note = ['.##', '.#.#', '.#', '##', '##'];
const _heart = ['.#.#.', '#####', '.###.', '..#..'];
const _sleep = ['#####', '...#', '..#', '.#', '#####'];
const _fur = Color(0xFFD77757),
    _ink = Color(0xFF1F1E1D),
    _pink = Color(0xFFE36B78);
const _beat = .9;

class _CatPainter extends CustomPainter {
  _CatPainter(this.mood, this.phase, this.pet, this.tone)
    : super(repaint: Listenable.merge([phase, pet]));

  final TerminalMood mood;
  final ValueListenable<double> phase;
  final ValueListenable<double?> pet;
  final TerminalTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / _columns;
    final paint = Paint()..isAntiAlias = false;
    void cell(double x, double y, double w, double h, Color c) {
      paint.color = c;
      final x1 = (x * unit).roundToDouble(), y1 = (y * unit).roundToDouble();
      canvas.drawRect(
        Rect.fromLTRB(
          x1,
          y1,
          ((x + w) * unit).roundToDouble(),
          ((y + h) * unit).roundToDouble(),
        ),
        paint,
      );
    }

    void glyph(List<String> rows, double x, double y, double s, Color c) {
      for (var dy = 0; dy < rows.length; dy++) {
        for (var dx = 0; dx < rows[dy].length; dx++) {
          if (rows[dy][dx] == '#') cell(x + dx * s, y + dy * s, s, s, c);
        }
      }
    }

    final p = phase.value;
    final t = pet.value;
    final beat = p % _beat / _beat;
    var lift = mood == TerminalMood.listening && beat < .22
        ? math.sin(beat / .22 * math.pi) * .5
        : 0.0;
    if (t != null && t < .36) {
      lift = math.max(lift, math.sin(t / .36 * math.pi));
    }
    lift = (lift * 2).roundToDouble() / 2;

    glyph(_sprite, 0, -lift, 1, _fur);
    final wag = t != null
        ? (t / .18).floor().isOdd
        : mood == TerminalMood.listening && (p / .45).floor().isOdd;
    for (final (x, y) in _tail[wag ? 1 : 0]) {
      cell(x, y - lift, 1, 1, _fur);
    }
    final blink = mood == TerminalMood.listening && p % 4.2 > 4.02;
    for (final x in _eyes) {
      if (t != null) {
        cell(x - .25, 5.4 - lift, .5, .4, _ink);
        cell(x + .25, 5 - lift, .5, .4, _ink);
        cell(x + .75, 5.4 - lift, .5, .4, _ink);
      } else if (mood == TerminalMood.napping || blink) {
        cell(x, 5.6, 1, .4, _ink);
      } else {
        cell(x, 5 - lift, 1, 1, _ink);
      }
    }
    if (t != null) {
      for (final (i, x) in [3.4, 8.6].indexed) {
        final k = (t - i * .35) / (TerminalCat.petSeconds - .35);
        if (k >= 0 && k < 1) {
          final a = math.min(math.sin(k * math.pi), 1.0);
          glyph(_heart, x, 1.6 - k * 2.2, .4, _pink.withValues(alpha: a));
        }
      }
      return;
    }
    switch (mood) {
      case TerminalMood.listening:
        for (final offset in [0.0, 1.2]) {
          final k = (p + offset) % 2.4 / 2.4;
          final a = math.sin(k * math.pi);
          glyph(
            _note,
            12.2 + offset * .9 + math.sin(k * math.pi * 2) * .25,
            .2 - k * 1.2,
            offset == 0 ? .6 : .45,
            tone.accent.withValues(alpha: a * .9),
          );
        }
      case TerminalMood.napping:
        final c = tone.muted.withValues(alpha: .8);
        glyph(_sleep, 12.2, .9, .42, c);
        glyph(_sleep, 13.6, 0, .3, c.withValues(alpha: .44));
      case TerminalMood.ready:
        break;
    }
  }

  @override
  bool shouldRepaint(_CatPainter old) => old.mood != mood || old.tone != tone;
}
