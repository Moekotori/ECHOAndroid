import 'dart:convert';
import 'dart:typed_data';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_matches.dart';
import 'package:echo_mobile/features/lyrics/lyrics_alignment.dart';
import 'package:echo_mobile/features/lyrics/lyrics_edit.dart';
import 'package:echo_mobile/features/lyrics/lyrics_export.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

LyricsAlignment _doc([String word = 'A']) => LyricsAlignment(
  LyricsEdit(
    selected: null,
    originalTime: (ms) => ms,
    current: [
      for (var i = 1; i <= 5; i++)
        LyricLine(
          Duration(seconds: i),
          word,
          words: [
            LyricWord(
              Duration(seconds: i),
              word,
              end: Duration(milliseconds: i * 1000 + 600),
            ),
          ],
          translation: '测试',
          romanization: 'Y',
        ),
    ],
  ),
);

Map<String, Object> _timing(int i, int shift) => {
  'index': i,
  'ends': Int32List.fromList([1]),
  'startsMs': Int32List.fromList([(i + 1) * 1000 + shift]),
  'endsMs': Int32List.fromList([(i + 1) * 1000 + shift + 300]),
};
LocalLyricsCandidate _candidate(String title) => LocalLyricsCandidate.fromMap({
  'name': 'Lyrics.json',
  'title': title,
  'text': '{}',
  'artist': 'test',
  'lossy': false,
});

class _Store implements LinkCredentialStore {
  @override
  Future<LinkCredential?> load(Uri origin) async => const LinkCredential(
    authorization: LinkAuthorization.paired,
    token: 'fixture',
    clientId: 'mobile',
  );
  @override
  Future<void> save(Uri origin, LinkCredential credential) async {}
  @override
  Future<void> remove(Uri origin) async {}
}

void main() {
  test(
    'constant shift keeps authored word length and tolerates an outlier',
    () {
      final doc = _doc();
      final out = doc.merge([
        for (int i = 0; i < 5; i++) _timing(i, i == 2 ? 800 : 250),
      ], calibrate: true);
      final lines = jsonDecode(out.json)['lines'] as List;
      expect(out.shift, 250);
      expect(lines[0]['start'], 1250);
      expect(lines[0]['words'].first['end'], 1850);
      expect(lines[2]['words'].first['start'], 3250);
      expect(lines[2]['translation'], '测试');
      expect(doc.draft.alignmentRows.first['start'], 1000);
    },
  );
  test(
    'accurate lyrics produce no edit, drift replaces only trusted lines',
    () {
      expect(
        () => _doc().merge([
          for (int i = 0; i < 5; i++) _timing(i, 25),
        ], calibrate: true),
        throwsFormatException,
      );
      final out = _doc().merge([
        for (final i in [0, 1, 3, 4]) _timing(i, i * 200),
      ], calibrate: true);
      expect(out.shift, isNull);
      final lines = jsonDecode(out.json)['lines'] as List;
      expect(lines[2]['words'].first['end'], 3600);
      expect(lines[4]['words'].first['end'], 6100);
    },
  );
  test(
    'candidate score reflects matched lead lines and conflicting ties have no winner',
    () {
      LyricMatch item(String word, int n) => LyricMatch(
        _candidate(word),
        _doc(word),
        [for (int i = 0; i < n; i++) _timing(i, 0)],
        [],
      );
      final a = item('A', 4), b = item('B', 4), c = item('C', 1);
      expect(a.percent, 80);
      expect(LyricRanking([a, b]).best, isNull);
      expect(LyricRanking([c, a]).best, a);
      expect(LyricRanking([c]).best, isNull);
    },
  );
  test(
    'export uses visible times once, escapes XML and preserves harmonies in JSON',
    () {
      const lines = [
        LyricLine(
          Duration(seconds: 1),
          'A & B',
          sourceAt: Duration(milliseconds: 900),
          translation: '甲 < 乙',
          words: [
            LyricWord(
              Duration(seconds: 1),
              'A ',
              end: Duration(milliseconds: 1200),
            ),
            LyricWord(
              Duration(milliseconds: 1400),
              '& B',
              end: Duration(milliseconds: 1900),
            ),
          ],
        ),
        LyricLine(Duration(seconds: 2), 'Oh', background: true),
      ];
      final out = LyricsExport(lines, delta: 30);
      expect(out.encode(LyricsFormat.plain), startsWith('[00:01.030]A & B'));
      expect(
        out.encode(LyricsFormat.enhanced),
        contains('<00:01.030>A <00:01.230><00:01.430>& B<00:01.930>'),
      );
      final xml = out.encode(LyricsFormat.ttml);
      expect(xml, contains('begin="00:00:01.030"'));
      expect(xml, contains('x-bg'));
      expect(xml, contains('甲 &lt; 乙'));
      final saved = jsonDecode(out.encode(LyricsFormat.echo));
      expect(saved['lines'][0]['start'], 1030);
      expect(saved['lines'][0]['words'][1]['start'], 1430);
      expect(saved['lines'][1]['background'], true);
      expect(
        LyricsExport.fileName('../a:b', LyricsFormat.echo),
        '_a_b.lyrics.json',
      );
    },
  );
  for (final paired in [false, true]) {
    test(
      'lyrics upload requires paired capability and sends only UTF-8 · paired=$paired',
      () async {
        var calls = 0;
        final target = paired
            ? LinkTarget.saved(Uri.parse('http://127.0.0.1:26789'))
            : LinkTarget.parse('127.0.0.1:26789');
        final session = CompanionSession(
          target,
          credentials: _Store(),
          client: MockClient((request) async {
            if (request.url.path.endsWith('/status')) {
              return http.Response(
                jsonEncode({
                  'device': {'id': 'PC', 'name': 'PC'},
                  'capabilities': {'lyricsUpload': true},
                  'playback': {
                    'state': 'stopped',
                    'positionMs': 0,
                    'durationMs': 0,
                  },
                }),
                200,
              );
            }
            calls++;
            expect(request.method, 'POST');
            expect(request.url.path, '/echo-link/v1/transfers/lyrics');
            expect(utf8.decode(request.bodyBytes), '[00:01.000]测试');
            expect(request.headers['authorization'], 'Bearer fixture');
            return http.Response('{"saved":true}', 200);
          }),
        );
        addTearDown(session.close);
        final device = await session.connect();
        expect(device.canUploadLyrics, paired);
        if (!paired) {
          await expectLater(
            session.transfers.uploadLyrics('test.lrc', 'text'),
            throwsA(isA<LinkException>()),
          );
          expect(calls, 0);
        } else {
          await expectLater(
            session.transfers.uploadLyrics('bad.exe', 'text'),
            throwsFormatException,
          );
          await session.transfers.uploadLyrics('test.lrc', '[00:01.000]测试');
          expect(calls, 1);
        }
      },
    );
  }
}
