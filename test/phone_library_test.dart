import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('phone casts bind destination and reject superseded receipts', () async {
    var revision = 1;
    final session = await _session(_Host([]), (route, body) {
      if (!route.endsWith('/status') && !route.endsWith('/command')) {
        return _defaultReply(route);
      }
      String occurrence() => 'pcepoch.$revision:${revision == 3 ? 2 : 1}';
      if (route.endsWith('/command')) {
        expect(body['handoffFrom'], {
          'epoch': 'pc-epoch',
          'revision': revision,
          'currentQueueId': occurrence(),
          'playbackId': 'p$revision',
          'playing': true,
        });
        expect(body['positionMs'], 0);
        revision++;
      }
      return {
        'device': {'id': 'pc', 'name': 'PC'},
        'capabilities': {
          'guardedPhoneHandoff': true,
          'guardedQueueHandoff': true,
        },
        'playback': {
          'epoch': 'pc-epoch',
          'revision': revision,
          'state': 'playing',
          'positionMs': 0,
          'durationMs': 5000,
          'queue': {
            'revision': revision,
            'currentQueueId': occurrence(),
            'total': revision == 3 ? 2 : 1,
          },
          'playbackId': 'p$revision',
        },
        'handoffReceipt': {
          'queueId': occurrence(),
          'playbackId': revision == 4 ? 'old' : 'p$revision',
        },
      };
    });
    final library = session.phoneLibrary!;
    await library.start(name: 'Phone');
    expect((await library.play('a')).playbackId, 'p2');
    final duplicate = await library.replaceQueue(['a', 'a'], startIndex: 1);
    expect(duplicate.playbackId, 'p3');
    expect(library.localQueueFor(duplicate)?.index, 1);
    expect(library.localQueueFor(duplicate)?.ids, ['a', 'a']);
    await expectLater(
      library.play('b'),
      throwsA(
        isA<LinkException>().having((e) => e.code, 'code', 'stale_queue'),
      ),
    );
    expect(revision, 4);
    expect(library.localQueueFor(session.currentPlayback!), isNull);
    await library.stop();
    expect(library.localQueueFor(duplicate), isNull);
  });

  test('switching zones while preparing a cast drops the command', () async {
    var zone = 1;
    final host = _Host([]);
    final session = await _session(host, (route, body) {
      expect(route.endsWith('/command'), isFalse);
      return {
        ..._defaultReply(route),
        if (route.endsWith('/status'))
          'capabilities': {
            'activeZone': zone,
            'playbackZones': [1, 2],
          },
      };
    });
    final library = session.phoneLibrary!;
    await library.start(name: 'Phone');
    host.delayedTracks = Completer<List<PhoneLibraryTrack>>();
    final sending = library.play('song');
    zone = 2;
    await session.selectZone(zone);
    host.delayedTracks!.complete([_track('song')]);
    await expectLater(
      sending,
      throwsA(
        isA<LinkException>().having((e) => e.code, 'code', 'zone_changed'),
      ),
    );
  });

  for (final needsAddress in [true, false]) {
    test(
      'registered but not yet reachable, needsAddress=$needsAddress',
      () async {
        final session = await _session(_Host([]), (route, body) {
          if (route == 'POST /echo-link/v1/phone-library') {
            return {
              ..._registered,
              'accessReady': false,
              'needsAddress': needsAddress,
            };
          }
          return _defaultReply(route);
        });
        final sharing = session.phoneLibrary!;
        await sharing.start(name: 'Phone');
        expect(
          sharing.state,
          needsAddress
              ? PhoneLibraryState.needsAddress
              : PhoneLibraryState.checkingAddress,
        );
        await expectLater(sharing.play('local'), throwsA(isA<LinkException>()));
        await sharing.stop();
        expect(sharing.state, PhoneLibraryState.inactive);
      },
    );
  }

  test('注册后投送单曲和重复队列，关闭时先撤销音源再注销', () async {
    final requests = <(String, Map<String, dynamic>)>[];
    final trace = <String>[];
    final host = _Host(trace);
    final session = await _session(host, (route, body) {
      requests.add((route, body));
      trace.add(route);
      return _defaultReply(route);
    });
    final share = session.phoneLibrary!;
    await expectLater(share.play('local'), throwsA(isA<LinkException>()));
    await Future.wait([share.start(name: '测试手机'), share.start(name: '测试手机')]);
    expect(share.state, PhoneLibraryState.sharing);
    expect(host.starts, 1);
    expect(requests[1].$1, 'POST /echo-link/v1/phone-library');
    expect(requests[1].$2, {
      'version': 1,
      'sessionId': _sessionId,
      'token': _token,
      'baseUrl': 'http://192.168.1.72:4040',
      'name': '测试手机',
    });

    const song = '本机/02';
    final pathId = base64Url.encode(utf8.encode(song)).replaceAll('=', '');
    final audio =
        'http://192.168.1.72:4040/echo-link/phone-stream/$_token/$pathId';
    await share.play(song, positionMs: 3800);
    final single = requests.last.$2;
    expect(single['command'], 'playRemoteStream');
    expect(single['target'], 'pc');
    expect(single['streamUrl'], audio);
    expect(single['positionMs'], 3800);
    expect(single['track']['id'], song);
    expect(single['track']['sourceRange'], {
      'startSeconds': 12.5,
      'endSeconds': 30.0,
    });
    expect(
      single['track']['artworkUrl'],
      'http://192.168.1.72:4040/echo-link/phone-art/$_token/$pathId',
    );

    await share.replaceQueue([song, song], startIndex: 1);
    final queue = requests.last.$2;
    expect(queue['command'], 'queueReplaceRemote');
    expect(queue['target'], 'pc');
    final items = (queue['items'] as List).cast<Map>();
    expect(items.map((item) => item['streamUrl']), [audio, audio]);
    expect(items.first['id'], isNot(items.last['id']));
    expect(queue['startTrackId'], items.last['id']);
    expect(queue, isNot(contains('positionMs')));

    await share.stop();
    expect(share.state, PhoneLibraryState.inactive);
    expect(trace.reversed.take(2), [
      'DELETE /echo-link/v1/phone-library/$_sessionId',
      'stop',
    ]);
  });

  test('停止时即刻撤销本机监听，并在进行中的注册结束后注销', () async {
    final entered = Completer<void>();
    final registration = Completer<Map<String, dynamic>>();
    addTearDown(() {
      if (!registration.isCompleted) registration.complete(_registered);
    });
    final trace = <String>[];
    final host = _Host(trace);
    final session = await _session(host, (route, body) {
      trace.add(route);
      if (route == 'POST /echo-link/v1/phone-library') {
        entered.complete();
        return registration.future;
      }
      return _defaultReply(route);
    });
    final share = session.phoneLibrary!;
    final start = expectLater(
      share.start(name: 'Test'),
      throwsA(isA<LinkException>()),
    );
    await entered.future.timeout(const Duration(seconds: 2));
    final stopped = share.stop();
    expect(trace.last, 'stop');
    registration.complete(_registered);
    await Future.wait([start, stopped]);
    expect(trace.last, 'DELETE /echo-link/v1/phone-library/$_sessionId');
    expect(trace, isNot(contains('renew')));
  });

  test('停止共享后丢弃尚未完成的投送查询', () async {
    final host = _Host([]);
    final commands = <String>[];
    final session = await _session(host, (route, body) {
      if (body['command'] case String command) commands.add(command);
      return _defaultReply(route);
    });
    final share = session.phoneLibrary!;
    await share.start(name: 'Test');
    host.delayedTracks = Completer();
    final casting = expectLater(
      share.play('song'),
      throwsA(isA<LinkException>()),
    );
    await share.stop();
    host.delayedTracks!.complete([_track('song')]);
    await casting;
    expect(commands, isEmpty);
  });

  test('曲库查询完成后核对投送选择，并读取最新进度', () async {
    final host = _Host([]);
    final commands = <Map<String, dynamic>>[];
    final session = await _session(host, (route, body) {
      if (body.containsKey('command')) commands.add(body);
      return _defaultReply(route);
    });
    final share = session.phoneLibrary!;
    await share.start(name: 'Test');
    final pending = host.delayedTracks = Completer();
    var positionMs = 1000;
    final cast = share.play('song', positionBeforeSend: () => positionMs);
    positionMs = 2200;
    pending.complete([_track('song')]);
    await cast;
    expect(commands.single['positionMs'], 2200);

    final queue = host.delayedTracks = Completer();
    final stale = expectLater(
      share.replaceQueue(
        ['song', 'song'],
        startIndex: 1,
        positionBeforeSend: () => throw const LinkException(
          'Selection changed',
          code: 'queueChanged',
        ),
      ),
      throwsA(
        isA<LinkException>().having((e) => e.code, 'code', 'queueChanged'),
      ),
    );
    queue.complete([_track('song'), _track('song')]);
    await stale;
    expect(commands, hasLength(1));
  });

  test('系统停止共享后仅注销匹配的手机发布', () async {
    final events = StreamController<String>.broadcast();
    addTearDown(events.close);
    final host = _RevocableHost(events.stream);
    final removed = Completer<void>();
    final session = await _session(host, (route, body) {
      if (route.startsWith('DELETE')) removed.complete();
      return _defaultReply(route);
    });
    final share = session.phoneLibrary!;
    await share.start(name: 'Test');
    events.add('unrelated-session');
    events.add(_sessionId);
    await removed.future.timeout(const Duration(seconds: 2));
    expect(share.state, PhoneLibraryState.inactive);
    expect(host.trace.where((event) => event == 'stop'), hasLength(1));
  });
}

const _sessionId = 'fixture-session-id';
const _token = 'fixture-local-token';
const _registered = {'version': 1, 'registered': true};

Future<CompanionSession> _session(
  PhoneLibraryHost host,
  FutureOr<Map<String, dynamic>> Function(String, Map<String, dynamic>) reply,
) async {
  final pc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => pc.close(force: true));
  pc.listen((request) async {
    expect(request.headers.value('x-echo-link-direct'), '1');
    expect(request.headers.value('x-echo-link-version'), '1');
    final methodPath = '${request.method} ${request.uri.path}';
    final data = await utf8.decoder.bind(request).join();
    final body = data.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(data) as Map<String, dynamic>;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(await reply(methodPath, body)));
    await request.response.close();
  });
  final session = CompanionSession(
    LinkTarget.parse('http://127.0.0.1:${pc.port}'),
    phoneLibraryHost: host,
  );
  addTearDown(() async {
    await session.phoneLibrary?.stop();
    session.close();
  });
  return session;
}

Map<String, dynamic> _defaultReply(String route) => switch (route) {
  'POST /echo-link/v1/phone-library' => _registered,
  'DELETE /echo-link/v1/phone-library/$_sessionId' => {'removed': true},
  'GET /echo-link/v1/status' || 'POST /echo-link/v1/playback/command' => {
    'device': {'id': 'pc', 'name': 'PC'},
    'playback': {'state': 'playing', 'positionMs': 0, 'durationMs': 5000},
  },
  _ => throw StateError('Unexpected route $route'),
};

PhoneLibraryTrack _track(String id) => PhoneLibraryTrack(
  id: id,
  title: 'Track',
  artist: 'Artist',
  durationMs: 17500,
  hasArtwork: true,
  audio: {'codec': 'flac'},
  sourceRange: const LinkSourceRange(startSeconds: 12.5, endSeconds: 30),
);

class _Host implements PhoneLibraryHost {
  _Host(this.trace);

  final List<String> trace;
  int starts = 0;
  Completer<List<PhoneLibraryTrack>>? delayedTracks;

  @override
  Future<PhoneLibraryPublication> start(
    Uri peer, {
    required int listenPort,
  }) async {
    starts++;
    expect(peer.host, '127.0.0.1');
    return PhoneLibraryPublication(
      _sessionId,
      Uri.parse('http://192.168.1.72:4040'),
      _token,
    );
  }

  @override
  Future<void> renew(String sessionId) async {
    expect(sessionId, _sessionId);
    trace.add('renew');
  }

  @override
  Future<void> stop(String sessionId) async {
    expect(sessionId, _sessionId);
    trace.add('stop');
  }

  @override
  Future<List<PhoneLibraryTrack>> tracks(
    String sessionId,
    List<String> trackIds,
  ) async {
    expect(sessionId, _sessionId);
    final late = delayedTracks;
    return late == null ? trackIds.map(_track).toList() : late.future;
  }
}

class _RevocableHost extends _Host implements PhoneLibraryRevocations {
  _RevocableHost(this.revocations) : super([]);

  @override
  final Stream<String> revocations;
}
