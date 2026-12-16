import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../lyric_line.dart';
import '../lyrics_clock.dart';

/// Geometry of the record, in a 200 × 200 canvas centred on (100, 100).
///
/// The lyric groove is a logarithmic spiral that stays still on screen while
/// the text slides along it. Glyphs are spaced by angle, not by arc length,
/// and shrink with the radius, so every glyph turns at the same rate as the
/// label: the whole record rotates as one piece.
abstract final class GrooveSpiral {
  static const unit = 200.0;
  static const center = Offset(100, 100);

  /// The stylus sits on the groove here, at twelve o'clock.
  static const needle = 74.0;

  /// Radial distance between neighbouring turns at the stylus.
  static const pitch = 15.0;
  static const _k = pitch / (2 * math.pi * needle);

  /// The groove's slant against a circle.
  static final lean = math.atan(_k);

  /// One full turn of history outside the stylus, two and a half to come.
  static const minAngle = -2 * math.pi * 1.1;
  static const maxAngle = 15.7;

  static double radius(double angle) => needle * math.exp(-_k * angle);

  static Offset at(double angle) {
    final r = radius(angle);
    return Offset(
      center.dx + r * math.sin(angle),
      center.dy - r * math.cos(angle),
    );
  }

  /// Opacity of lyrics that are not being sung, by their angle from the stylus.
  static double ink(double angle) {
    if (angle < 0) {
      return .34 * (1 - _smooth(.35, 1, angle / minAngle));
    }
    final t = angle / maxAngle;
    return (.62 - .42 * _smooth(0, .75, t)) * (1 - _smooth(.8, 1, t));
  }

  static double _smooth(double from, double to, double t) {
    final x = ((t - from) / (to - from)).clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }
}

/// One stretch of text cut into the groove.
class GrooveRun {
  GrooveRun(
    this.text,
    this.offset,
    this.width, {
    this.line,
    this.span = 0,
    this.at = Duration.zero,
    this.end = Duration.zero,
    Duration? sungEnd,
  }) : sungEnd = sungEnd ?? end;

  final String text;
  final LyricLine? line;

  /// Where the text starts along the groove, and how long it is.
  final double offset, width;

  /// Groove length the line owns, its silence included.
  final double span;
  final Duration at, end, sungEnd;

  /// How far through the sung part of the line the playback is.
  double fraction(Duration now) =>
      ((now - at).inMicroseconds / math.max(1, (sungEnd - at).inMicroseconds))
          .clamp(0.0, 1.0);
}

/// Lyrics laid end to end along the groove, and where the stylus is on them
/// at any moment of the song.
class GrooveTimeline {
  /// The record never turns slower than this while the song plays, so
  /// intros and instrumental breaks keep it spinning.
  static const minSpeed = 20.0;

  /// Space between two lines.
  static const gap = 21.0;

  GrooveTimeline.lyrics(
    LyricsClock clock,
    Duration duration,
    double Function(String) measure,
  ) {
    final timed = [
      for (final line in clock.lines)
        if (!line.at.isNegative && line.text.trim().isNotEmpty) line,
    ];
    final lead = timed.where((line) => !line.background).toList();
    final lines = lead.isEmpty ? timed : lead;
    var offset = 0.0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final next = lines.elementAtOrNull(i + 1);
      final lastEnd = line.at + const Duration(seconds: 4);
      final end = next?.at ?? (duration > lastEnd ? duration : lastEnd);
      final seconds = (end - line.at).inMicroseconds / 1e6;
      final width = measure(line.text);
      final span = math.max(width + gap, minSpeed * seconds);
      final natural =
          line.at +
          Duration(
            microseconds:
                (math.min(.88 * seconds, math.max(1.2, width / minSpeed)) * 1e6)
                    .round(),
          );
      final explicit = line.end ?? line.words.lastOrNull?.end;
      final sungEnd = explicit != null && explicit > line.at && explicit <= end
          ? explicit
          : natural;
      runs.add(
        GrooveRun(
          line.text,
          offset,
          width,
          line: line,
          span: span,
          at: line.at,
          end: end,
          sungEnd: sungEnd,
        ),
      );
      offset += span;
    }
    final first = runs.firstOrNull?.at.inMicroseconds ?? 0;
    _lead = math.max(52.5, minSpeed * first / 1e6);
  }

  /// Fixed lines, for the style preview and the cover page.
  GrooveTimeline.still(List<String> texts, double Function(String) measure) {
    var offset = 0.0;
    for (final text in texts) {
      final width = measure(text);
      runs.add(GrooveRun(text, offset, width, span: width + gap));
      offset += width + gap;
    }
  }

  final runs = <GrooveRun>[];
  double _lead = 0;

  int indexAt(Duration position) => _firstWhere((run) => run.at > position) - 1;

  int firstInView(double from) =>
      _firstWhere((run) => run.offset + run.width >= from);

  int _firstWhere(bool Function(GrooveRun) predicate) {
    var low = 0, high = runs.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (predicate(runs[middle])) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return low;
  }

  /// The groove position under the stylus. Continuous and never decreasing
  /// while the song plays forward.
  double cursor(Duration now) {
    if (runs.isEmpty) return 0;
    final index = indexAt(now);
    if (index < 0) {
      final start = math.max(1, runs.first.at.inMicroseconds);
      return -_lead * (1 - (now.inMicroseconds / start).clamp(0.0, 1.0));
    }
    final run = runs[index];
    final steady =
        run.span *
        ((now - run.at).inMicroseconds /
                math.max(1, (run.end - run.at).inMicroseconds))
            .clamp(0.0, 1.0);
    final breath =
        ((now - run.sungEnd).inMicroseconds /
                math.max(1, (run.end - run.sungEnd).inMicroseconds))
            .clamp(0.0, 1.0);
    final sung =
        run.width * run.fraction(now) + (run.span - run.width) * breath;
    return run.offset + math.min(run.span, math.max(steady, sung));
  }
}

/// Single-character text painters, shared by every frame of the record.
class GrooveGlyphs {
  static const size = 10.5;

  final _painters = <(String, Color), TextPainter>{};
  final _advances = <String, double>{};

  TextPainter _make(String char, Color color) => TextPainter(
    text: TextSpan(
      text: char,
      style: TextStyle(
        fontSize: size,
        height: 1,
        color: color,
        fontFamily: 'serif',
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  /// Width of a glyph plus its tracking.
  double advance(String char) => _advances.putIfAbsent(char, () {
    final painter = _make(char, const Color(0xFFFFFFFF));
    final width = painter.width;
    painter.dispose();
    return width + .4;
  });

  double measure(String text) => text.characters
      .take(160)
      .fold(0.0, (width, char) => width + advance(char));

  TextPainter glyph(String char, Color color) {
    // Dim levels are quantized, so this only trips on very long songs.
    if (_painters.length > 1600) release();
    return _painters.putIfAbsent((char, color), () => _make(char, color));
  }

  void release() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }
}
