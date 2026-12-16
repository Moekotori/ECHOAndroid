import 'dart:math';

import 'package:echo_mobile/features/lyrics/formats/lyrics_parser.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/preview/sample_lyrics_formats.dart';
import 'package:flutter_test/flutter_test.dart';

/// 对各格式样例做截断、删段、插入特殊字符，解析器只能正常返回或抛
/// [LyricsFormatException]，不能抛其他错误，返回的行也要满足基本约束。
void main() {
  const noise = [
    '<', '>', '[', ']', '(', ')', ',', ':', '{', '}', '"', "'", '\\', //
    '/', '&', '&#xD800;', '&#99999999;', '\n', '\r\n', '\n\n', '-->',
    '0', '9', '99999999', '-1', '.', ' ', '\t', '<!--', ']]>', '<![CDATA[',
    '<span begin="', 'begin="x"', '{\\k', '{\\kt99999}', '\\p1', 'Dialogue:',
    '[Events]', '<SYNC Start=', '<P Class=', '[language:', 'WEBVTT',
    '"lines":', '"lrc":', '"words":[', '😀', '\u0000',
  ];

  void check(String input, String label) {
    final ParsedLyrics p;
    try {
      p = LyricsParser.parse(input);
    } on LyricsFormatException {
      return;
    } catch (e, s) {
      fail('$label 抛出 ${e.runtimeType}: $e\n$s\n输入：$input');
    }
    for (var i = 0; i < p.lines.length; i++) {
      final l = p.lines[i];
      if (p.format == LyricsFormat.plain) {
        expect(l.at, LyricLine.untimed, reason: label);
      } else {
        expect(l.at.isNegative, isFalse, reason: label);
      }
      if (i > 0) {
        expect(l.at >= p.lines[i - 1].at, isTrue, reason: '$label 未排序');
      }
      if (l.hasWords) {
        expect(l.words.map((w) => w.text).join(), l.text, reason: label);
        for (final w in l.words) {
          expect(w.start.isNegative, isFalse, reason: label);
          if (w.end != null) {
            expect(w.end! >= w.start, isTrue, reason: '$label 词结束早于开始');
          }
        }
      }
      // 逐字进度在行内任意时刻都要落在 0~字数 之间。
      final end = i + 1 < p.lines.length ? p.lines[i + 1].at : null;
      for (final t in [
        Duration.zero,
        l.at,
        l.at + const Duration(milliseconds: 700),
        l.at + const Duration(minutes: 10),
      ]) {
        final sung = l.sungChars(t, lineEnd: end);
        expect(sung.isNaN, isFalse, reason: label);
        expect(sung >= 0 && sung <= l.text.length, isTrue, reason: label);
      }
    }
  }

  test('截断、删段、插入噪声都不会抛出意外错误', () {
    final rng = Random(20261201);
    for (final MapEntry(key: name, value: text) in sampleLyricsFiles.entries) {
      for (var n = 0; n < 400; n++) {
        var s = text;
        final ops = 1 + rng.nextInt(4);
        for (var k = 0; k < ops; k++) {
          if (s.isEmpty) break;
          final at = rng.nextInt(s.length + 1);
          switch (rng.nextInt(4)) {
            case 0:
              s = s.substring(0, at);
            case 1:
              final end = min(s.length, at + rng.nextInt(40));
              s = s.substring(0, at) + s.substring(end);
            case 2:
              s =
                  s.substring(0, at) +
                  noise[rng.nextInt(noise.length)] +
                  s.substring(at);
            default:
              final end = min(s.length, at + 1 + rng.nextInt(8));
              s =
                  s.substring(0, at) +
                  s.substring(at, end) * 3 +
                  s.substring(end);
          }
        }
        check(s, '$name #$n');
      }
    }
  });

  test('随机噪声拼成的文本', () {
    final rng = Random(7);
    for (var n = 0; n < 3000; n++) {
      final s = List.generate(
        1 + rng.nextInt(30),
        (_) => noise[rng.nextInt(noise.length)],
      ).join();
      check(s, 'noise #$n');
    }
  });

  test('各格式的极端输入', () {
    for (final s in [
      '[99:99.999]x',
      '[00:01.00]<00:05.00>后<00:01.00>前',
      '[1000,0](1000,0,0)',
      '[1000,500](900,99999999,0)字',
      '[0,0]<0,0,0>',
      '1\n00:00:05,000 --> 00:00:01,000\n倒序',
      '00:01.000 --> 00:02.000\n<00:03.000>越界',
      '<tt><p begin="1s"><span begin="2s">a</span><span>',
      '<tt><p begin="9999999999999999999s">a</p></tt>',
      '<tt><p>无时间</p></tt>',
      '<p begin="1s" end="0.5s">反向</p>',
      '{"lines":[{"startMs":-5,"text":"负"}]}',
      '{"lines":[{"startMs":1e400,"text":"大"}]}',
      '{"lines":[{"words":[{"startMs":5,"endMs":1,"text":"反"}]}]}',
      '{"lrc":{"lyric":"{\\"lrc\\":1}"}}',
      '[{"text":"a","startMs":"x"}]',
      '[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,,,0,0,0,,{\\k99999999999}a',
      '[Events]\nFormat: Text\nDialogue: x',
      '<SAMI><SYNC Start=99999999999999999999><P>a',
      '[language:!!!]\n[0,100]<0,10,0>a',
      '[language:${'e30='}]\n[0,100]<0,10,0>a',
      '<tt><p begin="1e999s"><span begin="NaNs">a</span></p></tt>',
      '<tt><p begin="1s" dur="1e999ms">a</p></tt>',
      '[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,,,0,0,0,,{\\k9999999999999999999999999}a',
      '{"lrc":{"lyric":"{\\"lrc\\":{\\"lyric\\":\\"[00:01.00]a\\"}}"}}',
      '{"lines":[{"startMs":1e300,"text":"大"}]}',
      '<tt>${'<span>' * 5000}<p begin="1s">a</p></tt>',
      '[language:${'WzFd'}]\n[0,100]<0,10,0>a',
      '\uFEFF[00:01.00]带 BOM',
    ]) {
      check(s, s);
    }
  });
}
