import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _status(String state) => http.Response(
  jsonEncode({
    'device': {'name': 'PC'},
    'capabilities': {
      'guardedHandoffPause': true,
      'companionPlaybackControls': true,
    },
    'playback': {
      'state': state,
      'positionMs': 23,
      'durationMs': 1000,
      'playbackId': 'instance:7',
      'track': {'id': '7', 'title': 'Track', 'artist': 'Artist'},
    },
  }),
  200,
);

void main() {
  test(
    'queue handoff forwards duplicate occurrences, position and guarded pause',
    () async {
      final writes = <Map<String, dynamic>>[];
      final session = CompanionSession(
        LinkTarget.parse('http://192.168.1.8:26789'),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/status')) return _status('playing');
          expect(request.url.path, '/echo-link/v1/playback/command');
          final command = jsonDecode(request.body) as Map<String, dynamic>;
          writes.add(command);
          return _status(command['command'] == 'pause' ? 'paused' : 'playing');
        }),
      );
      addTearDown(session.close);
      await session.replaceQueue(['7', '8', '7'], positionMs: 4200);
      expect((await session.pauseHandoff('instance:7')).playing, isFalse);
      expect(writes, [
        {
          'command': 'queueReplace',
          'output': 'pc',
          'trackIds': ['7', '8', '7'],
          'startIndex': 0,
          'positionMs': 4200,
        },
        {'command': 'pause', 'playbackId': 'instance:7'},
      ]);
    },
  );

  test(
    'audio diagnostics fetches one byte without sending pairing credentials',
    () async {
      final session = CompanionSession(
        LinkTarget.parse(
          'echo://pair?host=192.168.1.8&port=26789&token=example',
        ),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stream')) {
            return http.Response(
              '{"track":{"streamUrl":"http://example.invalid/echo-link/media/opaque"}}',
              200,
            );
          }
          expect(request.url.host, '192.168.1.8');
          expect(request.headers['Range'], 'bytes=0-0');
          expect(request.headers.containsKey('authorization'), isFalse);
          return http.Response.bytes(
            [9],
            206,
            headers: {'content-range': 'bytes 0-0/1000'},
          );
        }),
      );
      addTearDown(session.close);
      await session.catalog.probeStream(await session.catalog.stream('7'));
    },
  );
}
