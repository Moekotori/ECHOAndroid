import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/link_phone_presence.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';

class _NativePlayback extends Fake implements LocalPlayback {
  final snapshots = StreamController<LocalPlaybackSnapshot>.broadcast(
    sync: true,
  );
  @override
  Stream<LocalPlaybackSnapshot> get state => snapshots.stream;
}

void main() {
  test(
    'linked native playback automatically publishes, changes and clears even on disconnect during a write',
    () async {
      final native = _NativePlayback();
      final player = PlayerController(playback: native);
      final remote = RemoteController()..setForeground(false);
      final reporter = LinkPhonePresence(remote, player)..start();
      addTearDown(() async {
        reporter.dispose();
        remote.dispose();
        player.dispose();
        await native.snapshots.close();
      });
      final writes = <Map<String, dynamic>>[];
      final lastAck = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final arrivals = StreamController<void>();
      final received = StreamIterator(arrivals.stream);
      addTearDown(received.cancel);
      server.listen((request) async {
        if (request.uri.path == '/echo-link/v1/status') {
          request.response.write(
            jsonEncode({
              'device': {'id': 'pc', 'name': 'PC'},
              'capabilities': {
                'phonePresence': true,
                'phonePresenceDetails': true,
              },
              'playback': {'state': 'idle', 'durationMs': 0, 'positionMs': 0},
            }),
          );
        } else {
          expect(request.method, 'PUT');
          expect(request.uri.path, '/echo-link/v1/phone-presence');
          expect(request.headers.value('X-ECHO-Link-Direct'), '1');
          final body =
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, dynamic>;
          writes.add(body);
          arrivals.add(null);
          if (body['track']?['title'] == 'Last song') await lastAck.future;
          request.response.statusCode = 204;
        }
        await request.response.close();
      });
      final session = CompanionSession(
        LinkTarget.parse('http://127.0.0.1:${server.port}'),
      );
      void play(
        String title, {
        bool playing = true,
        int seconds = 0,
        double rate = 1,
      }) => native.snapshots.add(
        LocalPlaybackSnapshot(
          trackId: 'source',
          title: title,
          artist: 'Artist',
          album: 'Album',
          duration: const Duration(seconds: 120),
          position: Duration(seconds: seconds),
          speed: rate,
          playing: playing,
        ),
      );
      play('Already playing');
      remote.open(session, sample: false);
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(writes.single['track'], {
        'title': 'Already playing',
        'artist': 'Artist',
        'album': 'Album',
        'durationMs': 120000,
        'positionMs': inInclusiveRange(0, 999),
        'playbackRate': 1.0,
      });
      play('New song');
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(writes.last['track']['title'], 'New song');
      play('New song', seconds: 47);
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(
        writes.last['track']['positionMs'],
        inInclusiveRange(47000, 47999),
      );
      play('New song', seconds: 47, rate: 1.5);
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(writes.last['track']['playbackRate'], 1.5);
      play('New song', playing: false);
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(writes.last['track'], isNull);
      play('Last song');
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(writes.last['track']['title'], 'Last song');
      remote.disconnect();
      lastAck.complete();
      await received.moveNext().timeout(const Duration(seconds: 3));
      expect(writes.last['track'], isNull);
      expect(writes.length, 7);
      expect(writes.map((w) => w['publicationId']).toSet().length, 1);
    },
  );
}
