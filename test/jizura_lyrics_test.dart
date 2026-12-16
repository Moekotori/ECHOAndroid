import 'package:echo_mobile/features/lyrics/jizura/jizura_lyrics.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('writes timed lines as LRC with literal markup characters', () {
    final lrc = jizuraLrc([
      const LyricLine(Duration(milliseconds: 4930), '青春の病に侵され'),
      const LyricLine(
        Duration(minutes: 1, seconds: 2, milliseconds: 470),
        'A/B *C* | D',
      ),
      const LyricLine(Duration(seconds: 70), '#夢は短し'),
      const LyricLine(Duration(seconds: 80), 'harmony', background: true),
      const LyricLine(Duration(seconds: 90), '   '),
      const LyricLine(LyricLine.untimed, 'untimed'),
    ]);
    expect(
      lrc,
      '[00:04.93]青春の病に侵され\n'
      '[01:02.47]A／B ＊C＊ ｜ D\n'
      '[01:10.00]＃夢は短し\n',
    );
  });

  test('adds the translation as the note only when asked', () {
    const lines = [
      LyricLine(Duration(seconds: 37), '近いと思ったら', translation: '以为很近'),
    ];
    expect(jizuraLrc(lines), '[00:37.00]近いと思ったら\n');
    expect(jizuraLrc(lines, translation: true), '[00:37.00]近いと思ったら|以为很近\n');
  });

  test('needs at least one timed line', () {
    expect(
      jizuraCanPlay(const [LyricLine(LyricLine.untimed, 'plain')]),
      isFalse,
    );
    expect(jizuraCanPlay(const [LyricLine(Duration.zero, 'go')]), isTrue);
  });
}
