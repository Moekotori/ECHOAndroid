import 'dart:convert';

import 'package:echo_mobile/features/connect/pc_lyrics.dart';
import 'package:echo_mobile/features/lyrics/formats/lyrics_parser.dart';
import 'package:echo_mobile/features/lyrics/ios_local_lyrics.dart';
import 'package:echo_mobile/features/lyrics/lyrics_edit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Files 导入的整轨与单曲歌词使用各自的时间轴，读音分词可跨端往返', () {
    final documents = IosLocalLyrics({
      'startMs': 4013,
      'endMs': 9500,
      'beforeMs': 1000,
      'selected': [
        {
          'role': 'primary',
          'name': 'B.lrc',
          'text': '[00:01.20]selected',
          'whole': '0',
        },
      ],
      'sources': [
        {
          'role': 'primary',
          'name': 'Disc.lrc',
          'text': '[00:01]A\n[00:05]B',
          'whole': '1',
        },
        {
          'role': 'translation',
          'name': 'Disc.zh.lrc',
          'language': 'zh',
          'text': '[00:01]甲\n[00:05]乙',
          'whole': '1',
        },
        {
          'role': 'translation',
          'name': 'Disc.en.lrc',
          'language': 'en',
          'text': '[00:05]Second',
          'whole': '1',
        },
        {
          'role': 'romanization',
          'name': 'Disc.r.lys',
          'text': '[4]b(5000,125)i(5125,125)',
          'whole': '1',
        },
      ],
    });
    expect(documents.selected.single.at.inMilliseconds, 1200);
    final local = documents.local(sidecarFirst: true);
    for (final line in [
      local.single,
      pcLyricsFromResponse(iosSharedLyrics(local)).single,
    ]) {
      expect(line.text, 'B');
      expect(line.at.inMilliseconds, 1987);
      expect(line.translationFor('zh'), '乙');
      expect(line.translationFor('en'), 'Second');
      expect(line.romanizationWords.last.start.inMilliseconds, 2112);
    }
  });

  test('编辑行时间同步移动独立读音时钟', () {
    final lines = pcLyricsFromResponse({
      'kind': 'synced',
      'lines': [
        {
          'text': 'A',
          'timeMs': 1000,
          'romanization': 'ab',
          'romanizationWords': [
            {'startMs': 1100, 'endMs': 1200, 'text': 'a'},
            {'startMs': 1200, 'endMs': 1500, 'text': 'b'},
          ],
        },
      ],
    });
    final edit = LyricsEdit(
      selected: null,
      current: lines,
      originalTime: (v) => v,
    );
    final row = jsonDecode(edit.apply('[00:01.300]A').text)['lines'][0];
    expect(row['romanizationWords'][0]['start'], 1400);
    expect(row['romanizationWords'][1]['end'], 1800);
  });

  test('PC 文件与 Echo Link 使用各自的偏移约定，保留读音逐字', () {
    final row = {
      'timeMs': 1000,
      'text': 'AB',
      'romanization': 'a b',
      'words': [
        {'startMs': 1000, 'text': 'AB'},
      ],
      'romanizationWords': [
        {'startMs': 1100, 'text': 'a'},
        {'startMs': 1350, 'text': 'b'},
      ],
    };
    final doc = {
      'schema': 'echo.lyrics',
      'version': 1,
      'offsetMs': 300,
      'lines': [row],
    };
    final file = LyricsParser.parse(jsonEncode(doc)).lines.single;
    final link = pcLyricsFromResponse({
      'kind': 'synced',
      'offsetMs': -300,
      'lines': [row],
    }).single;
    for (final line in [file, link]) {
      expect(line.at.inMilliseconds, 700);
      expect(line.words.single.start.inMilliseconds, 700);
      expect(line.romanizationWords.last.start.inMilliseconds, 1050);
      expect(line.pronouncedChars(const Duration(milliseconds: 925)), 1);
    }
    expect(
      LyricsParser.parse(
        jsonEncode({...doc, 'schema': 'other'}),
      ).lines.single.at.inMilliseconds,
      1300,
    );
  });

  test('纯文本结构、旧版回退、混排无轴段落和多语行', () {
    final plain = pcLyricsFromResponse({
      'kind': 'plain',
      'plainText': 'A',
      'lines': [
        {'text': 'A', 'translation': 'B', 'agentId': 'v1'},
      ],
    }).single;
    expect(plain.at.isNegative, true);
    expect(plain.translation, 'B');
    expect(plain.speaker, 'v1');
    expect(
      pcLyricsFromResponse({
        'kind': 'synced',
        'lines': [],
        'syncedText': '[00:01]A',
        'offsetMs': -200,
      }).single.at.inMilliseconds,
      800,
    );
    expect(
      LyricsParser.parse('{"lines":[],"lrc":"[00:01]A"}').lines.single.text,
      'A',
    );
    final note = LyricsParser.parse(
      '<tt><body><p>head</p><p begin="1s"><span begin="1s">A</span></p><p>tail</p></body></tt>',
    ).lines.single;
    expect(note.text, 'head\nA\ntail');
    expect(note.at.inMilliseconds, 1000);
    final lrc = LyricsParser.parse(
      '[00:01]A\n[00:01]B\n[00:01]C\n[00:01]D',
    ).lines.single;
    expect(lrc.translation, 'B');
    expect(lrc.romanization, 'C');
    expect(lrc.alternates.single.text, 'D');
  });

  test('Lyricify 和字幕导入保留边界和相对词时钟', () {
    for (final entry in {
      'lys': '[4]A(1000,250)B(1250,250)',
      'ksc': "karaoke.add('00:01.000','00:01.500','[A]B','250,250');",
      'json3':
          '{"events":[{"tStartMs":1000,"dDurationMs":500,"segs":[{"utf8":"A"},{"tOffsetMs":250,"utf8":"B"}]}]}',
      'ytt':
          '<timedtext><body><p t="1000" d="500"><s>A</s><s t="250">B</s></p></body></timedtext>',
      'lyricsfile.yml':
          "lines:\n  - text: 'AB'\n    start_ms: 1000\n    end_ms: 1500\n    words:\n      - text: 'A'\n        start_ms: 1000\n      - text: 'B'\n        start_ms: 1250",
      'lyl': '[1000,1500]AB',
      'mpl2': '[10][15]/AB',
      'bcc': '{"body":[{"from":1,"to":1.5,"content":"AB"}]}',
      'srv1': '<transcript><text start="1" dur="0.5">AB</text></transcript>',
    }.entries) {
      final l = LyricsParser.parse(
        entry.value,
        fileName: 'x.${entry.key}',
      ).lines.single;
      expect(l.text, 'AB', reason: entry.key);
      expect(l.at.inMilliseconds, 1000, reason: entry.key);
      expect(l.end?.inMilliseconds, 1500, reason: entry.key);
      if (!{'lyl', 'mpl2', 'bcc', 'srv1'}.contains(entry.key)) {
        expect(l.words.last.start.inMilliseconds, 1250, reason: entry.key);
      }
    }
    final lines = LyricsParser.parse(
      '[Lyricify Quick Export]\n[lyrics: format@Lyricify Syllable]\n[4]A(1000,500)\n[7]B(1200,100)\n[translation: format@LRC]\n[00:01]C',
      fileName: 'x.lqe',
    ).lines;
    expect(lines.first.translation, 'C');
    expect(lines.last.background, true);
  });
}
