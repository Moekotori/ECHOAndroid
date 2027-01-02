import 'package:flutter_test/flutter_test.dart';

import '../tool/check_duo_input.dart' show checkTrace;

List<String> _round() {
  final lines = [
    '1 start round=123456 display=2',
    '2 B ready=true path=channel round=123456',
  ];
  var seq = 0;
  var count = 0;
  for (final scene in ['initial', 'upper', 'lower']) {
    count++;
    if (scene != 'initial') lines.add('3 touch=$scene path=channel');
    for (final key in [
      'up',
      'down',
      'left',
      'right',
      'A',
      'B',
      'X',
      'Y',
      'L1',
      'R1',
      'L2',
    ]) {
      for (final phase in ['down', 'up']) {
        seq++;
        final stamp = '#$seq $key:$phase:${100 + seq} path=channel';
        final effect = phase == 'up' ? 'up' : key;
        lines.add('4 host $stamp via=key device=45 src=1025 code=96 repeat=0');
        lines.add('5 B $stamp match=true effect=$effect count=$count');
      }
    }
  }
  return lines;
}

void main() {
  test(
    'one route with three touch contexts and late receipts pairs by seq',
    () {
      final lines = _round();
      final late = lines.removeAt(3);
      lines.add(late);
      final result = checkTrace(lines);
      expect(result.code, 0, reason: result.lines.join('\n'));
      expect(result.lines.first, contains('已配对 66'));
    },
  );

  test(
    'ready alone, or input before touching both screens, is insufficient',
    () {
      expect(checkTrace(_round().take(2)).code, 2);
      // Ready and the whole initial scene only: clean pairs, but the upper
      // and lower touch contexts are still missing.
      expect(checkTrace(_round().take(46)).code, 2);
    },
  );

  test(
    'missing, duplicate, mismatched and cross-round receipts are rejected',
    () {
      final lines = _round();
      expect(checkTrace([...lines]..removeAt(3)).code, 1);
      expect(checkTrace([...lines, lines[3]]).code, 1);
      expect(checkTrace([...lines, ...lines]).code, 1);
      for (final replacement in ['count=2', 'count=0', 'count=10']) {
        final bad = [...lines];
        bad[3] = bad[3].replaceFirst('count=1', replacement);
        expect(checkTrace(bad).code, 1);
      }
      final stale = [...lines];
      stale[1] = stale[1].replaceFirst('123456', '999999');
      expect(checkTrace(stale).code, 1);
    },
  );
}
