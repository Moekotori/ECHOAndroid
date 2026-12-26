import 'dart:convert';
import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/playback_continuation.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Phone extends PlayerController {
  Phone(this.active);
  final bool active;
  @override
  LocalPlaybackSnapshot get nativeState => LocalPlaybackSnapshot(
    playing: active,
    queueRevision: 3,
    queueIndex: 0,
    trackId: 'scope:A',
    linkTrackId: 'A',
    linkSourceKey: 'device:pc-a',
    hasNext: true,
    position: position,
    duration: duration,
  );
  @override
  Duration get position => const Duration(seconds: 7);
  @override
  Duration get duration => const Duration(seconds: 60);
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const methods = MethodChannel('app.echo.platform/playback');
  for (final mode in [
    'playing',
    'paused',
    'stale',
    'wrongOccurrence',
    'wrongInstance',
    'missingReceipt',
    'legacy',
  ]) {
    final active = mode != 'paused';
    test('phone queue handoff $mode', () async {
      final local = <String>[];
      final posted = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(methods, (call) async {
        local.add(call.method);
        return call.method == 'linkHandoffWindow' ? ['A', 'B', 'A'] : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
      final phone = Phone(active);
      addTearDown(phone.dispose);
      const epoch = '00000000000000000000000000000001';
      final session = CompanionSession(
        LinkTarget.parse('http://127.0.0.1:26789'),
        client: MockClient((request) async {
          final post = request.method == 'POST';
          if (post) {
            posted.add(jsonDecode(request.body) as Map<String, dynamic>);
          }
          // The PC was at revision 7 on the first read. A second controller
          // changes its selection before the replacement reaches the PC.
          if (post && mode == 'stale' && posted.last['handoffFrom'] != null) {
            return http.Response('{"error":"stale_queue"}', 409);
          }
          final q = post ? 9 : 7;
          return http.Response(
            jsonEncode({
              'device': {'name': 'PC', 'id': 'pc-a'},
              'capabilities': {
                'companionPlaybackControls': true,
                'guardedQueueHandoff': mode != 'legacy',
              },
              if (post && mode != 'legacy' && mode != 'missingReceipt')
                'handoffReceipt': {
                  'queueId': mode == 'wrongOccurrence'
                      ? '$epoch.$q:3'
                      : '$epoch.$q:1',
                  'playbackId': mode == 'wrongInstance'
                      ? '$epoch:18'
                      : '$epoch:$q',
                },
              'playback': {
                'epoch': epoch,
                'state': 'playing',
                'positionMs': post ? 25000 : 6000,
                'durationMs': 60000,
                'track': {
                  'id': post ? 'A' : 'X',
                  'title': 'test',
                  'artist': 'artist',
                },
                'playbackId': '$epoch:$q',
                'queue': {
                  'revision': q,
                  'currentQueueId': '$epoch.$q:1',
                  'total': post ? 3 : 1,
                },
              },
            }),
            200,
          );
        }),
      );
      addTearDown(session.close);
      final call = handoffQueueToPc(session, phone, () => true);
      final reject = [
        'stale',
        'wrongOccurrence',
        'wrongInstance',
        'missingReceipt',
      ].contains(mode);
      if (reject) {
        await expectLater(call, throwsA(isA<LinkException>()));
      } else {
        await call;
      }
      expect(posted.single['trackIds'], ['A', 'B', 'A']);
      expect(posted.single['positionMs'], 7000);
      if (mode == 'legacy') {
        expect(posted.single.containsKey('handoffFrom'), isFalse);
      } else {
        expect(posted.single['handoffFrom'], {
          'epoch': epoch,
          'revision': 7,
          'playing': true,
          'currentQueueId': '$epoch.7:1',
          'playbackId': '$epoch:7',
        });
      }
      expect(local, [
        'linkHandoffWindow',
        if (active && !reject) 'pauseHandoff',
      ]);
    });
  }
}
