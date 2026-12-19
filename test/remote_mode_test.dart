import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/preview/sample_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('only the latest pending shuffle rule is sent to the PC', () async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final firstWrite = Completer<void>();
    final rules = <String>[];
    var current = 'avoid-recent';
    final session = CompanionSession(
      LinkTarget.parse('192.168.1.2'),
      client: MockClient((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['command'], 'setShuffleRule');
          rules.add(body['rule'] as String);
          if (rules.length == 1) await firstWrite.future;
          current = rules.last;
        }
        return http.Response(
          jsonEncode({
            'device': {'name': 'PC'},
            'capabilities': {
              'companionPlaybackControls': true,
              'playbackActions': ['setShuffleRule'],
            },
            'playback': {
              'state': 'idle',
              'positionMs': 0,
              'durationMs': 0,
              'shuffleRule': current,
            },
          }),
          200,
        );
      }),
    );

    remote.setForeground(false);
    remote.open(session, sample: false);
    await pumpEventQueue();
    expect(remote.supportsShuffleRule, isTrue);
    remote.setShuffleRule(LinkShuffleRule.allowRepeats);
    remote.setShuffleRule(LinkShuffleRule.complete);
    remote.setShuffleRule(LinkShuffleRule.avoidRecent100);
    await pumpEventQueue();
    expect(rules, ['allow-repeats']);
    firstWrite.complete();
    await pumpEventQueue();
    expect(rules, ['allow-repeats', 'avoid-recent-100']);
    expect(
      remote.connectedPlayback?.shuffleRule,
      LinkShuffleRule.avoidRecent100,
    );
    remote.disconnect();
  });

  testWidgets('retries the first status read after transient failure', (
    tester,
  ) async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final requests = <(String, String)>[];
    final session = CompanionSession(
      LinkTarget.parse('192.168.1.2'),
      client: MockClient((request) async {
        requests.add((request.method, request.url.path));
        if (requests.length == 1) return http.Response('{}', 503);
        return http.Response(
          '{"device":{"name":"PC"},"playback":{"state":"paused",'
          '"positionMs":0,"durationMs":1000}}',
          200,
        );
      }),
    );

    remote.open(session, sample: false);
    await tester.pump();
    expect(requests, hasLength(1));
    expect(remote.hasError, isTrue);
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
    expect(requests.length, greaterThanOrEqualTo(2));
    expect(
      requests.every((request) => request == ('GET', '/echo-link/v1/status')),
      isTrue,
      reason: '$requests',
    );
    expect(remote.connectedDevice?.name, 'PC');
    expect(remote.hasError, isFalse);
    remote.disconnect();
    await tester.pump();
  });

  testWidgets('建连卡住时按时结束等待，迟到的成功响应不会恢复旧状态', (tester) async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final pending = Completer<http.Response>();
    final session = CompanionSession(
      LinkTarget.parse('192.168.2.10'),
      client: MockClient((_) => pending.future),
    );
    remote.open(session, sample: false);
    await tester.pump();
    expect(remote.busy, isTrue);
    await tester.pump(const Duration(seconds: 6));
    expect(remote.busy, isFalse);
    expect(remote.hasError, isTrue);
    pending.complete(
      http.Response(
        '{"device":{"name":"PC"},"playback":{"state":"idle","positionMs":0,"durationMs":0}}',
        200,
      ),
    );
    await tester.pump();
    expect(session.currentDevice, isNull);
    remote.disconnect();
  });

  testWidgets('does not retry a rejected first status read', (tester) async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    var requests = 0;
    final session = CompanionSession(
      LinkTarget.parse('192.168.1.2'),
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 401);
      }),
    );

    remote.open(session, sample: false);
    await tester.pump();
    expect(remote.requiresPairing, isTrue);
    remote.setForeground(false);
    remote.setForeground(true);
    await tester.pump(const Duration(seconds: 16));
    expect(requests, 1);
  });

  testWidgets('只读电脑拒绝授权后停止轮询和前台重试', (tester) async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    var requests = 0;
    final session = CompanionSession(
      LinkTarget.discovered(
        Uri.parse('http://192.168.1.2'),
        LinkRole.libraryOnly,
      ),
      client: MockClient((_) async {
        if (++requests > 1) return http.Response('{}', 403);
        return http.Response(
          '{"device":{"name":"PC"},"capabilities":{"playbackControl":false}}',
          200,
        );
      }),
    );
    remote.open(session, sample: false);
    await tester.pump();
    expect(remote.connectedDevice?.name, 'PC');
    await tester.pump(const Duration(seconds: 8));
    expect(remote.hasError, isTrue);
    await tester.pump(const Duration(seconds: 8));
    remote.setForeground(false);
    remote.setForeground(true);
    await tester.pump();
    expect(requests, 2);
    remote.disconnect();
  });

  test('遥控模式归会话所有：点播送到电脑，断开后复位', () async {
    final remote = RemoteController();
    addTearDown(remote.dispose);

    remote.setRemoteMode(true);
    expect(remote.remoteMode, isFalse, reason: '没有会话时不能开启');

    remote.open(SampleRemote(), sample: true);
    await pumpEventQueue();
    remote.setRemoteMode(true);
    expect(remote.remoteMode, isTrue);

    remote.playOnPc(const [
      PcQueueEntry(
        id: 'p1',
        title: 'Blue in Green',
        artist: 'Miles Davis',
        durationMs: 337000,
      ),
      PcQueueEntry(
        id: 'p2',
        title: 'So What',
        artist: 'Miles Davis',
        durationMs: 562000,
      ),
    ], 1);
    await pumpEventQueue();
    expect(remote.playback?.title, 'So What');
    expect(remote.playback?.playing, isTrue);

    remote.skip(1);
    await pumpEventQueue();
    expect(remote.playback?.title, 'Blue in Green', reason: '队尾下一首回到开头');
    remote.skip(-1);
    await pumpEventQueue();
    expect(remote.playback?.title, 'So What');

    remote.disconnect();
    expect(remote.remoteMode, isFalse);
  });
}
