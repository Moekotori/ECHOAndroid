import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/pc_lyrics.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Duration ms(int value) => Duration(milliseconds: value);

void main() {
  test('PC 分词省略空格时保留原文和逐字时间，正文不同则退回整行', () {
    final lines = pcLyricsFromResponse({
      'kind': 'synced',
      'offsetMs': -100,
      'lines': [
        {
          'timeMs': 1000,
          'text': 'Stay  here',
          'words': [
            {'startMs': 1000, 'endMs': 1400, 'text': 'Stay'},
            {'startMs': 1500, 'endMs': 2300, 'text': 'here'},
          ],
          'backgroundVocals': [
            {
              'timeMs': 1100,
              'text': 'la la',
              'words': [
                {'startMs': 1100, 'text': 'la'},
                {'startMs': 1400, 'text': 'la'},
              ],
            },
          ],
        },
        {
          'timeMs': 2400,
          'text': 'Different',
          'words': [
            {'startMs': 2400, 'text': 'wrong'},
          ],
        },
      ],
    });
    expect(lines.first.words.map((w) => w.text), ['Stay  ', 'here']);
    expect(lines.first.words.first.end, ms(1300));
    expect(lines.first.words.last.start, ms(1400));
    expect(lines[1].words.map((w) => w.text), ['la ', 'la']);
    expect(lines[1].background, isTrue);
    expect(lines.last.words, isEmpty);
    expect(lines.last.text, 'Different');
  });

  test(
    'Echo Link keeps the nested harmony, end times and lyric offset',
    () async {
      final session = CompanionSession(
        LinkTarget.parse('192.168.1.2'),
        client: MockClient((request) async {
          expect(request.url.path, '/echo-link/peer/v1/lyrics');
          expect(request.url.queryParameters['id'], 'song');
          return http.Response(
            jsonEncode({
              'lyrics': {
                'kind': 'synced',
                'offsetMs': 100,
                'lines': [
                  {
                    'timeMs': 1000,
                    'endMs': 2600,
                    'agentId': 'lead',
                    'text': 'Lead',
                    'translation': 'Default',
                    'kana': 'リード',
                    'alternateTexts': [
                      {'role': 'translation', 'language': 'ja', 'text': '主旋律'},
                      {
                        'role': 'alternate',
                        'language': 'en',
                        'text': 'Lead vocal',
                      },
                    ],
                    'backgroundVocals': [
                      {
                        'timeMs': 1700,
                        'endMs': 2300,
                        'agentId': 'harmony',
                        'text': 'Oh',
                      },
                    ],
                  },
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(session.close);
      final lines = await loadPcLyrics(session, 'song');
      expect(lines.map((line) => line.text), ['Lead', 'Oh']);
      expect(lines.first.end, ms(2700));
      expect(lines.first.translationFor('ja'), '主旋律');
      expect(lines.first.pronunciation, 'リード');
      expect(lines.first.alternates.map((row) => row.role), [
        'translation',
        'alternate',
        'kana',
      ]);
      expect(lines.last.at, ms(1800));
      expect(lines.last.end, ms(2400));
      expect(lines.last.speaker, 'harmony');
      expect(lines.last.background, isTrue);
    },
  );

  test(
    'overlapping voices keep independent highlight boundaries and a lead anchor',
    () {
      var position = ms(0);
      final clock = LyricsClock(
        position: () => position,
        lines: [
          LyricLine(ms(1000), 'Lead', end: ms(2500), speaker: 'one'),
          LyricLine(
            ms(1500),
            'Harmony',
            end: ms(3100),
            background: true,
            speaker: 'two',
          ),
          LyricLine(ms(2900), 'Next lead', end: ms(3700), speaker: 'one'),
        ],
      );
      addTearDown(clock.dispose);
      void seek(int at, Set<int> active, int anchor) {
        position = ms(at);
        clock.sync();
        expect(clock.activeRows.value, active, reason: '$at ms');
        expect(clock.value, anchor);
      }

      seek(1400, {0}, 0);
      seek(1500, {0, 1}, 0);
      seek(2500, {1}, 0);
      seek(2900, {1, 2}, 2);
      seek(3100, {2}, 2);
      seek(3700, {}, 2);
      seek(1700, {0, 1}, 0);
    },
  );

  test(
    'plain LRC grouping uses the next later lead and respects Bluetooth timing',
    () {
      final clock = LyricsClock(
        position: () => ms(2200),
        delay: ms(300),
        lines: [
          LyricLine(ms(1000), 'A'),
          LyricLine(ms(1000), 'B'),
          LyricLine(ms(2000), 'C'),
        ],
      );
      addTearDown(clock.dispose);
      expect(clock.endOf(0), ms(2000));
      expect(clock.activeRows.value, {0, 1});
      clock.delay = Duration.zero;
      clock.sync();
      expect(clock.activeRows.value, {2});
    },
  );
}
