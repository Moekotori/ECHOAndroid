import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/playback_continuation.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _epoch = '00000000-0000-0000-0000-000000000001';
const _prefix = '00000000000000000000000000000001.7';
const _channel = MethodChannel('app.echo.platform/playback');

http.Response _json(Object value, [int code = 200]) =>
    http.Response(jsonEncode(value), code);

Map<String, Object> _snapshot({
  int zone = 1,
  int selected = 2,
  bool playing = true,
}) => {
  'device': {'id': 'pc', 'name': 'Desk'},
  'capabilities': {
    'activeZone': zone,
    'playbackZones': [1, 2],
    'guardedQueueHandoff': true,
    'guardedHandoffPause': true,
    'companionPlaybackControls': true,
    'songTransfers': true,
  },
  'playback': {
    'state': playing ? 'playing' : 'paused',
    'epoch': zone == 1 ? _epoch : 'zone2',
    'positionMs': 1700,
    'durationMs': 60000,
    'playbackId': 'instance:$selected',
    'queue': {
      'total': 56,
      'revision': 7,
      'currentQueueId': '$_prefix:$selected',
    },
    'track': {
      'id': selected == 18 ? '2' : '$selected',
      'title': 'Song',
      'artist': 'Artist',
    },
  },
};

class _Phone extends PlayerController {
  int revision = 1;
  @override
  LocalPlaybackSnapshot get nativeState => LocalPlaybackSnapshot(
    queueRevision: revision,
    queueIndex: 0,
    trackId: 'local:2',
    linkSourceKey: 'device:pc',
    linkTrackId: '2',
    hasNext: true,
    playing: true,
    duration: duration,
    position: position,
  );
  @override
  Duration get position => const Duration(seconds: 8);
  @override
  Duration get duration => const Duration(minutes: 1);
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final target = LinkTarget.parse('http://127.0.0.1:26789');

  test(
    'handoff starts immediately, skips unsupported rows and reaches the final page',
    () async {
      final phone = _Phone();
      addTearDown(phone.dispose);
      final granted = <String>[];
      late Map<Object?, Object?> first;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'playLinkHandoff');
        first = call.arguments as Map<Object?, Object?>;
        phone.revision++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      var paused = false;
      var changed = false;
      final session = CompanionSession(
        target,
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/status')) return _json(_snapshot());
          if (path.endsWith('/queue')) {
            final page = int.parse(request.url.queryParameters['page']!);
            return _json({
              'currentQueueId': '$_prefix:2',
              'revision': changed ? 8 : 7,
              'total': 56,
              'pageSize': 24,
              'page': page,
              'items': [
                for (
                  var i = (page - 1) * 24 + 1;
                  i <= page * 24 && i <= 56;
                  i++
                )
                  {
                    'queueId': '$_prefix:$i',
                    'trackId': i == 3
                        ? 'item-7-3'
                        : i == 18
                        ? '2'
                        : '$i',
                    'title': 'Song $i',
                    'artist': 'Artist',
                    'durationMs': 60000,
                  },
              ],
            });
          }
          if (path.endsWith('/stream')) {
            final id = request.url.pathSegments.reversed.elementAt(1);
            granted.add(id);
            if (id == '4') return _json({'error': 'unavailable'}, 415);
            return _json({
              'streamUrl': '/echo-link/media/stream$id',
              'track': {'durationMs': 60000},
            });
          }
          expect(jsonDecode(request.body)['command'], 'pause');
          expect(jsonDecode(request.body)['playbackId'], 'instance:2');
          paused = true;
          return _json(_snapshot(playing: false));
        }),
      );
      addTearDown(session.close);
      await handoffQueueToPhone(session, phone, () => true);
      expect(granted, ['2']);
      expect(paused, isTrue);
      final rows = (first['tracks'] as List).cast<Map>().toList();
      expect(rows.single['sourceQueueId'], '$_prefix:2');
      var cursor = first['continuation'] as Map?;
      var partial = 0;
      while (cursor != null) {
        final next = await loadHandoffPage(
          session,
          cursor,
          () => true,
          onPartial: () => partial++,
        );
        rows.addAll((next['tracks'] as List).cast<Map>());
        cursor = next['continuation'] as Map?;
      }
      expect(partial, 1);
      expect(granted, isNot(contains('item-7-3')));
      expect(rows.length, 53);
      expect(rows.last['sourceQueueId'], '$_prefix:56');
      expect(
        rows.where((item) => item['trackId'] == '2').last['sourceQueueId'],
        '$_prefix:18',
      );
      changed = true;
      await expectLater(
        loadHandoffPage(session, first['continuation'] as Map, () => true),
        throwsA(isA<LinkException>()),
      );
    },
  );

  test(
    'return to the exact repeated occurrence without replacing the original queue',
    () async {
      final phone = _Phone();
      addTearDown(phone.dispose);
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call.method);
        if (call.method == 'linkHandoffWindow') {
          return {
            'trackIds': ['2', '3', '2'],
            'startIndex': 2,
            'sourceQueueId': '$_prefix:18',
          };
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final session = CompanionSession(
        target,
        client: MockClient((request) async {
          if (request.method == 'GET') return _json(_snapshot(playing: false));
          final body = jsonDecode(request.body);
          expect(body['command'], 'playQueueItem');
          expect(body['queueId'], '$_prefix:18');
          expect(body['positionMs'], 8000);
          expect(body['handoffFrom']['currentQueueId'], '$_prefix:2');
          return _json({
            ..._snapshot(selected: 18),
            'handoffReceipt': {
              'queueId': '$_prefix:18',
              'playbackId': 'instance:18',
            },
          });
        }),
      );
      addTearDown(session.close);
      await handoffQueueToPc(session, phone, () => true);
      expect(calls, ['linkHandoffWindow', 'pauseHandoff']);
    },
  );

  test(
    'zone switch isolates status, queue and commands, including stale reads',
    () async {
      final waiting = Completer<http.Response>();
      final started = Completer<void>();
      var delay = false, fail = false;
      final session = CompanionSession(
        target,
        client: MockClient((request) async {
          final zone = int.parse(request.url.queryParameters['zone'] ?? '1');
          if (request.url.path.endsWith('/status')) {
            if (fail) return _json({}, 409);
            if (delay && zone == 1) {
              started.complete();
              return waiting.future;
            }
            return _json(_snapshot(zone: zone));
          }
          expect(zone, 2);
          if (request.url.path.endsWith('/queue')) {
            return _json({
              'revision': 7,
              'pageSize': 50,
              'page': 1,
              'total': 0,
              'items': [],
            });
          }
          return _json(_snapshot(zone: 2));
        }),
      );
      addTearDown(session.close);
      expect((await session.connect()).playbackZones, [1, 2]);
      delay = true;
      final stale = session.read();
      await started.future;
      await session.selectZone(2);
      waiting.complete(_json(_snapshot()));
      await expectLater(stale, throwsA(isA<LinkException>()));
      expect(session.currentPlayback?.epoch, 'zone2');
      await session.collectionSync.personal();
      await session.queue();
      await session.setVolume(.3);
      fail = true;
      await expectLater(session.selectZone(1), throwsA(isA<LinkException>()));
      expect(session.currentDevice?.activeZone, 2);
      fail = delay = false;
      await session.selectZone(1);
      expect(session.currentPlayback?.epoch, _epoch);
    },
  );

  test(
    'paired zone keeps actions and one-use event tickets on the same player',
    () async {
      var wrongStatus = false;
      final requests = <String>[];
      final session = CompanionSession(
        LinkTarget.parse(
          'echo://pair?host=127.0.0.1&pairingId=id&secret=sample',
        ),
        client: MockClient((request) async {
          final path = request.url.path;
          final zone = int.parse(request.url.queryParameters['zone'] ?? '1');
          if (path.endsWith('/pair')) {
            return _json({
              'apiVersion': 2,
              'clientId': 'phone',
              'accessToken': 'test',
            });
          }
          expect(path, startsWith('/echo-link/v2/'));
          if (path.endsWith('/status')) {
            return _json(_snapshot(zone: wrongStatus ? 1 : zone));
          }
          expect(zone, 2);
          requests.add(path);
          if (path.endsWith('/actions/playback')) {
            final body = jsonDecode(request.body);
            expect(body['action'], 'pause');
            return _json({'ok': true, 'requestId': body['requestId']});
          }
          if (path.endsWith('/events/ticket')) {
            return _json({
              'ticket': 'single_use',
              'eventsUrl': '/echo-link/v2/events?ticket=single_use&zone=2',
            });
          }
          expect(path, endsWith('/events'));
          expect(request.url.queryParameters['ticket'], 'single_use');
          expect(request.headers.containsKey('authorization'), isFalse);
          final data = jsonEncode({
            'type': 'snapshot',
            'snapshot': _snapshot(zone: 2)['playback'],
          });
          return http.Response(
            'data: $data\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      addTearDown(session.close);
      expect((await session.connect()).canTransferSongs, isTrue);
      await session.selectZone(2);
      await session.pause();
      expect((await session.events.first).playback.epoch, 'zone2');
      expect(requests, [
        '/echo-link/v2/actions/playback',
        '/echo-link/v2/events/ticket',
        '/echo-link/v2/events',
      ]);
      wrongStatus = true;
      await expectLater(session.read(), throwsA(isA<LinkException>()));
      expect(session.currentDevice?.activeZone, 2);
      expect(session.currentPlayback?.epoch, 'zone2');
    },
  );

  test(
    'transfer capability is shared, split files require standalone download support',
    () {
      final player = _snapshot();
      expect(
        LinkDevice.fromJson(
          player,
          LinkRole.player,
          LinkAuthorization.paired,
        ).canTransferSongs,
        isTrue,
      );
      expect(
        LinkDevice.fromJson(
          player,
          LinkRole.libraryOnly,
          LinkAuthorization.direct,
        ).canTransferSongs,
        isFalse,
      );
      for (final codec in ['CUE/FLAC', 'cue/WAV', 'CUE']) {
        expect(
          LinkCatalogEntry.fromJson({
            'kind': 'track',
            'id': '1',
            'title': 'Track',
            'canPlay': true,
            'codec': codec,
            'canDownload': true,
          }).canDownload,
          isTrue,
        );
        expect(
          LinkCatalogEntry.fromJson({
            'kind': 'track',
            'id': '1',
            'title': 'Track',
            'canPlay': true,
            'codec': codec,
          }).canDownload,
          isFalse,
        );
      }
    },
  );
}
