import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/playback_continuation.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const methods = MethodChannel('app.echo.platform/playback');
  const events = EventChannel('app.echo.platform/playback/state');

  test('续播使用最新曲内进度，仅回传给原 PC，切歌时取消', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final playerReady = Completer<MockStreamHandlerEventSink>();
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          playerReady.complete(sink);
        },
      ),
    );
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    final phone = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() async {
      phone.dispose();
      await Future<void>.delayed(Duration.zero);
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    final sink = await playerReady.future;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = 'http://127.0.0.1:${server.port}';
    final session = HttpOverrides.runWithHttpOverrides(
      () => CompanionSession(LinkTarget.parse(origin)),
      _LoopbackHttpOverrides(),
    );
    addTearDown(session.close);
    var position = 1200;
    var playbackId = 'pc:1';
    var deviceId = 'pc-a';
    var changeTrackWhenGranting = false;
    final handoffs = <Map<String, dynamic>>[];

    Map<String, Object> status() => {
      'device': {'id': deviceId, 'name': 'PC'},
      'playback': {
        'positionMs': position,
        'durationMs': 60000,
        'state': 'paused',
        'playbackId': playbackId,
        'track': {'id': 'cue-2', 'title': 'Second', 'artist': 'Artist'},
      },
    };

    server.listen((request) async {
      final Object body;
      final path = request.uri.path;
      if (path.endsWith('/status')) {
        body = status();
      } else if (path.endsWith('/stream')) {
        expect(path, '/echo-link/v1/library/tracks/cue-2/stream');
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'target': 'phone',
          'acceptDsd': true,
          if (LocalPlayback.supportsTta) 'acceptTta': true,
          'sourceRange': 1,
        });
        position = 2700;
        if (changeTrackWhenGranting) playbackId = 'pc:2';
        body = {
          'streamUrl': 'http://different-address:26789/echo-link/media/grant',
          'expiresAtEpochMs': DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
          'track': {'title': 'Second', 'artist': 'Artist', 'durationMs': 60000},
          'sourceRange': {'startSeconds': 80.013333, 'endSeconds': 140.026667},
        };
      } else {
        expect(path, '/echo-link/v1/playback/command');
        handoffs.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        body = status();
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
      await request.response.close();
    });

    expect(
      (await continueOnPhone(session, phone, () => true)).positionMs,
      2700,
    );
    expect(calls.single.method, 'playLinkTrack');
    expect(calls.single.arguments, {
      'sourceKey': 'device:pc-a',
      'trackId': 'cue-2',
      'url': '$origin/echo-link/media/grant',
      'title': 'Second',
      'artist': 'Artist',
      'album': null,
      'durationMs': 60000,
      'clipStartMs': 80013,
      'clipEndMs': 140026,
      'clipStartUs': 80013333,
      'clipEndUs': 140026667,
      'positionMs': 2700,
    });

    sink.success({
      'trackId': 'scoped-id',
      'linkTrackId': 'cue-2',
      'linkSourceKey': 'device:pc-a',
      'playing': false,
      'buffering': false,
      'positionMs': 4100,
      'durationMs': 60000,
      'speed': 1.0,
      'hasNext': false,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    });
    await Future<void>.delayed(Duration.zero);
    await continueOnPc(session, phone, () => true);
    expect(handoffs.single, {
      'command': 'handoff',
      'target': 'pc',
      'trackId': 'cue-2',
      'positionMs': 4100,
    });

    deviceId = 'pc-b';
    await expectLater(
      continueOnPc(session, phone, () => true),
      throwsA(isA<LinkException>()),
    );
    expect(handoffs, hasLength(1));

    changeTrackWhenGranting = true;
    await expectLater(
      continueOnPhone(session, phone, () => true),
      throwsA(isA<LinkException>()),
    );
    expect(calls, hasLength(1));
  });
}

class _LoopbackHttpOverrides extends HttpOverrides {}
