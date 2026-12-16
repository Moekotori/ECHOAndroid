import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/styles/groove_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ms = Duration(milliseconds: 1);
  final lines = [
    const LyricLine(Duration(seconds: 12), 'first line'),
    const LyricLine(
      Duration(seconds: 15),
      'a much longer second line of words',
    ),
    // A long instrumental break after this one.
    const LyricLine(Duration(seconds: 18), 'third'),
    const LyricLine(Duration(seconds: 50), 'fourth line'),
  ];
  final clock = LyricsClock(lines: lines, position: () => Duration.zero);
  final timeline = GrooveTimeline.lyrics(
    clock,
    const Duration(seconds: 60),
    (text) => text.length * 10.0,
  );
  tearDownAll(clock.dispose);

  test('唱盘随播放连续前进，不倒退也不停顿', () {
    var last = timeline.cursor(Duration.zero);
    for (var t = 100; t <= 60000; t += 100) {
      final now = timeline.cursor(ms * t);
      expect(now, greaterThanOrEqualTo(last), reason: '$t ms');
      // Never slower than the floor, intro and instrumental break included.
      expect(
        now - last,
        greaterThanOrEqualTo(GrooveTimeline.minSpeed * .1 - 1e-6),
        reason: '$t ms',
      );
      last = now;
    }
  });

  test('每句开始时唱针正好落在这句开头', () {
    for (final run in timeline.runs) {
      expect(timeline.cursor(run.at), closeTo(run.offset, 1e-6));
    }
  });

  test('第一句之前从唱针前方转进来', () {
    expect(timeline.cursor(Duration.zero), lessThan(0));
    expect(timeline.cursor(lines.first.at), 0);
  });
}
