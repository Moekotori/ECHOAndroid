import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('电脑未能连接所选 HQPlayer 时保留输出和可重试原因', () {
    final playback = RemotePlayback.fromSnapshot('PC', {
      'state': 'stopped',
      'durationMs': 0,
      'positionMs': 0,
      'output': {
        'mode': 'hqplayer',
        'deviceName': 'HQPlayer',
        'errorCode': 'hqplayer_unavailable',
      },
    });
    expect(playback.outputMode, 'hqplayer');
    expect(playback.outputErrorCode, 'hqplayer_unavailable');
  });

  test('Android 发现可识别大小写不同的 GPUI 只读 Bridge 广播', () {
    final device = DiscoveredLinkDevice.fromPlatform({
      'host': '192.168.1.20',
      'port': 26789,
      'serviceName': 'ECHO Bridge',
      'txt': {
        'deviceID': 'pc-bridge',
        'Role': 'bridge',
        'Library': '1',
        'RemoteControl': '0',
        'apiPath': '/echo-link/peer/v1',
      },
    });

    expect(device.id, 'pc-bridge');
    expect(device.target.roleHint, LinkRole.libraryOnly);
  });

  test('裸地址使用 GPUI 默认端口，显式 URL 保留自己的端口', () {
    expect(LinkTarget.parse('192.168.1.2').origin.port, 26789);
    expect(LinkTarget.parse('https://music.example').origin.port, 443);
    expect(
      () => LinkTarget.parse('echo://pair?host=pc'),
      throwsFormatException,
    );
  });

  test('saved authorization can be retried in the same session', () async {
    final origin = Uri.parse('http://127.0.0.1:26789');
    final store = _FixtureCredentials();
    var requests = 0;
    final session = CompanionSession(
      LinkTarget.saved(origin),
      credentials: store,
      client: MockClient((request) async {
        requests++;
        expect(request.url.path, '/echo-link/v2/status');
        expect(request.headers['authorization'], 'Bearer fixture-token');
        return http.Response(
          '{"device":{"name":"PC"},"playback":'
          '{"state":"paused","positionMs":0,"durationMs":1000}}',
          200,
        );
      }),
    );
    addTearDown(session.close);
    await expectLater(
      session.connect(),
      throwsA(
        isA<LinkException>().having(
          (error) => error.code,
          'code',
          'credential_missing',
        ),
      ),
    );
    await store.save(
      origin,
      const LinkCredential(
        token: 'fixture-token',
        authorization: LinkAuthorization.paired,
      ),
    );
    final devices = await Future.wait([session.connect(), session.connect()]);
    expect(devices.map((device) => device.name), ['PC', 'PC']);
    expect(requests, 1);
  });

  for (final paired in [false, true]) {
    test('GPUI ${paired ? "配对" : "直连"}后读取状态和执行指令', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = <String>[];
      final bodies = <Map<String, dynamic>>[];
      final auth = <String?>[];
      final direct = <String?>[];
      final versions = <String?>[];
      var shuffleRule = 'avoid-recent';
      final httpOrigin = 'http://127.0.0.1:${server.port}';
      final link = Uri(
        scheme: 'echo',
        host: 'pair',
        queryParameters: {
          'host': '127.0.0.1',
          'port': '${server.port}',
          'pairingId': 'sample',
          'secret': 'fixture',
        },
      );
      final address = paired
          ? '$httpOrigin/echo-link/v2/remote#pair=${Uri.encodeComponent(link.toString())}'
          : httpOrigin;
      server.listen((request) async {
        received.add('${request.method} ${request.uri.path}');
        auth.add(request.headers.value('authorization'));
        direct.add(request.headers.value('x-echo-link-direct'));
        versions.add(request.headers.value('x-echo-link-version'));
        if (request.method == 'POST') {
          bodies.add(
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>,
          );
          if (bodies.last['rule'] case final String rule) shuffleRule = rule;
        }
        request.response.headers.contentType = ContentType.json;
        final pairing = request.uri.path.endsWith('/pair');
        final action = request.uri.path.endsWith('/actions/playback');
        request.response.statusCode = pairing ? 201 : 200;
        request.response.write(
          jsonEncode(
            pairing
                ? {
                    'apiVersion': 2,
                    'clientId': 'sample-client',
                    'accessToken': 'fixture-token',
                  }
                : action
                ? {'ok': true, 'requestId': bodies.last['requestId']}
                : {
                    'device': {'name': '测试 PC'},
                    'capabilities': {
                      'companionPlaybackControls': true,
                      'playbackActions': ['setShuffleRule'],
                    },
                    'playback': {
                      'state': 'paused',
                      'positionMs': 1000,
                      'durationMs': 5000.0,
                      'shuffleRule': shuffleRule,
                      if (paired) 'playbackId': 'edition:3',
                      'track': {'title': 'One', 'artist': 'Two'},
                    },
                  },
          ),
        );
        await request.response.close();
      });
      final session = CompanionSession(LinkTarget.parse(address));
      addTearDown(session.close);
      expect((await session.read()).device, '测试 PC');
      expect((await session.toggle()).playing, false);
      expect((await session.seek(3500)).durationMs, 5000);
      expect(received, [
        if (paired) 'POST /echo-link/v2/pair',
        paired ? 'GET /echo-link/v2/status' : 'GET /echo-link/v1/status',
        'POST /echo-link/v1/playback/command',
        if (paired) 'GET /echo-link/v2/status',
        paired
            ? 'POST /echo-link/v2/actions/playback'
            : 'POST /echo-link/v1/playback/command',
        if (paired) 'GET /echo-link/v2/status',
      ]);
      if (paired) {
        expect(bodies.last, {
          'action': 'seek',
          'positionMs': 3500,
          'playbackId': 'edition:3',
          'requestId': matches(RegExp(r'^[a-f0-9]{32}$')),
        });
      } else {
        expect(bodies.last, {'command': 'seekTo', 'positionMs': 3500});
      }
      expect(bodies[bodies.length - 2], {'command': 'playPause'});
      if (paired) expect(bodies.first['pairingId'], 'sample');
      expect(versions.last, '1');
      expect(auth.last, paired ? 'Bearer fixture-token' : null);
      expect(direct.last, paired ? null : '1');
      expect(
        session.currentDevice?.supportsPlaybackAction('setShuffleRule'),
        isTrue,
      );
      expect(session.currentPlayback?.shuffleRule, LinkShuffleRule.avoidRecent);
      final next = await session.setShuffleRule(LinkShuffleRule.avoidRecent100);
      expect(next.shuffleRule, LinkShuffleRule.avoidRecent100);
      expect(bodies.last, {
        if (paired) ...{
          'action': 'setShuffleRule',
          'requestId': matches(RegExp(r'^[a-f0-9]{32}$')),
        } else
          'command': 'setShuffleRule',
        'rule': 'avoid-recent-100',
      });
    });
  }

  test('v2 共用一次配对，按队列条目区分同一曲目并接收版本化推送', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = Uri.parse('http://127.0.0.1:${server.port}');
    final paths = <String>[];
    final store = _FixtureCredentials();
    Map<String, dynamic> snapshot(int revision, String state) => {
      'epoch': 'server-epoch',
      'revision': revision,
      'state': state,
      'positionMs': 250,
      'durationMs': 1000,
      'shuffleRule': revision == 3 ? 'allow-repeats' : 'avoid-recent',
      'track': {'id': 'same', 'title': '回声', 'artist': 'ECHO'},
    };
    server.listen((request) async {
      final path = request.uri.path;
      paths.add(path);
      if (path == '/echo-link/v2/phone-presence') {
        expect(request.method, 'PUT');
        expect(request.headers.value('authorization'), 'Bearer fixture-token');
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'track': null,
          'publicationId': matches(RegExp(r'^[0-9a-f]{32}$')),
        });
        request.response.statusCode = 204;
      } else if (path == '/echo-link/v2/events') {
        expect(request.uri.queryParameters['ticket'], 'sample-ticket');
        expect(request.headers.value('authorization'), isNull);
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write(': heartbeat\r\n\r\n');
        request.response.write('event: playback.state.changed\r\ndata: ');
        request.response.add(
          utf8.encode(
            jsonEncode({
              'type': 'playback.state.changed',
              'snapshot': snapshot(3, 'playing'),
            }),
          ),
        );
        request.response.write('\r\n\r\n');
      } else {
        request.response.headers.contentType = ContentType.json;
        await request.drain<void>();
        if (!path.endsWith('/pair')) {
          expect(
            request.headers.value('authorization'),
            'Bearer fixture-token',
          );
        }
        request.response.write(
          jsonEncode(switch (path) {
            '/echo-link/v2/pair' => {
              'apiVersion': 2,
              'clientId': 'sample-client',
              'accessToken': 'fixture-token',
            },
            '/echo-link/v2/status' => {
              'device': {'id': 'test-pc', 'name': '测试 PC'},
              'playback': snapshot(2, 'paused'),
            },
            '/echo-link/v2/queue' => {
              'revision': 7,
              'currentQueueId': '7:25',
              'page': 2,
              'pageSize': 24,
              'total': 26,
              'items': [
                for (final i in [25, 26])
                  {
                    'queueId': '7:$i',
                    'trackId': 'same',
                    'title': '回声',
                    'artist': 'ECHO',
                    'durationMs': 1000,
                  },
              ],
            },
            '/echo-link/v2/events/ticket' => {
              'ticket': 'sample-ticket',
              'eventsUrl': '/echo-link/v2/events?ticket=sample-ticket',
            },
            _ => throw StateError('Unexpected route $path'),
          }),
        );
      }
      await request.response.close();
    });
    final session = CompanionSession(
      LinkTarget.parse(
        'echo://pair?host=${origin.host}&port=${origin.port}&pairingId=sample&secret=fixture',
      ),
      credentials: store,
    );
    addTearDown(session.close);
    final connected = await Future.wait([session.connect(), session.connect()]);
    expect(identical(connected.first, connected.last), isTrue);
    await session.updatePhonePresence();
    final queue = await session.queue(page: 2);
    expect(queue.items.map((item) => item.trackId), ['same', 'same']);
    expect(queue.items.map((item) => item.index), [24, 25]);
    expect(queue.items.map((item) => item.occurrenceId), ['7:25', '7:26']);
    final event = await session.events.first.timeout(
      const Duration(seconds: 2),
    );
    expect(event.type, 'playback.state.changed');
    expect(event.playback.title, '回声');
    expect(event.playback.shuffleRule, LinkShuffleRule.allowRepeats);
    expect((await session.read()).revision, 3);
    session.close();
    final reconnected = CompanionSession(
      LinkTarget.saved(origin),
      credentials: store,
    );
    addTearDown(reconnected.close);
    expect(
      (await reconnected.connect()).authorization,
      LinkAuthorization.paired,
    );
    expect(paths.where((path) => path == '/echo-link/v2/pair'), hasLength(1));
  });

  test('只读 Bridge 走 peer 曲库和音源范围，拒绝遥控', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((request) async {
      expect(request.method, 'GET');
      expect(request.headers.value('x-echo-link-direct'), '1');
      expect(request.headers.value('authorization'), isNull);
      final path = request.uri.path;
      if (path == '/echo-link/v1/status') request.response.statusCode = 404;
      if (path == '/echo-link/peer/v1/catalog') {
        expect(request.uri.queryParameters, {
          'kind': 'songs',
          'page': '2',
          'q': '声音 +',
          'sort': 'titleAsc',
          'parentKind': 'folder',
          'parentId': 'works/live&a',
        });
      }
      if (path == '/echo-link/peer/v1/stream') {
        expect(request.uri.queryParameters, {'id': 'song', 'sourceRange': '1'});
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(switch (path) {
          '/echo-link/v1/status' => {
            'error': {'code': 'library_read_only'},
          },
          '/echo-link/peer/v1/device' => {
            'device': {'id': 'bridge', 'name': '只读曲库'},
            'capabilities': {'playbackControl': false, 'library': true},
          },
          '/echo-link/peer/v1/catalog' => {
            'catalog': {
              'entries': [
                {'id': 'song', 'kind': 'track', 'title': 'Track'},
              ],
              'page': 2,
              'pageSize': 50,
              'total': 150,
              'supportsScopedSearch': true,
            },
          },
          '/echo-link/peer/v1/stream' => {
            'track': {
              'id': 'song',
              'streamUrl':
                  'http://advertised.local/echo-link/media/opaque-grant',
              'sourceRange': {'startSeconds': 1.25, 'endSeconds': 30.5},
            },
          },
          _ => throw StateError('Unexpected route $path'),
        }),
      );
      await request.response.close();
    });
    final session = CompanionSession(LinkTarget.parse(origin.toString()));
    addTearDown(session.close);
    expect((await session.connect()).role, LinkRole.libraryOnly);
    await expectLater(
      session.toggle(),
      throwsA(
        isA<LinkException>().having(
          (error) => error.code,
          'code',
          'library_read_only',
        ),
      ),
    );
    final page = await session.catalog.browse(
      query: '声音 +',
      sort: 'titleAsc',
      page: 2,
      parentKind: LinkCatalogParent.folder,
      parentId: 'works/live&a',
    );
    expect(page.entries.single.id, 'song');
    expect(page.hasNext, isTrue);
    final stream = await session.catalog.stream('song', sourceRange: true);
    expect(stream.url, origin.resolve('/echo-link/media/opaque-grant'));
    expect(stream.sourceRange?.endSeconds, 30.5);
  });

  test('取消旧曲库查询后同一会话可以马上搜索', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final started = Completer<void>();
    server.listen((request) async {
      expect(request.uri.path, '/echo-link/peer/v1/catalog');
      if (request.uri.queryParameters['q'] == 'old') {
        started.complete();
        return;
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'catalog': {
            'entries': [
              {'id': 'new', 'kind': 'track', 'title': 'New song'},
            ],
            'page': 1,
            'pageSize': 50,
            'total': 1,
          },
        }),
      );
      await request.response.close();
    });
    final session = CompanionSession(
      LinkTarget.parse('http://127.0.0.1:${server.port}'),
    );
    addTearDown(session.close);
    final abort = Completer<void>();
    final old = expectLater(
      session.catalog.browse(query: 'old', abort: abort.future),
      throwsA(isA<LinkException>()),
    );
    await started.future.timeout(const Duration(seconds: 2));
    abort.complete();
    await old.timeout(const Duration(seconds: 2));
    expect(
      (await session.catalog.browse(query: 'new')).entries.single.id,
      'new',
    );
  });

  for (final (extension, mime) in const [
    ('dsf', 'audio/dsf'),
    ('dsd', 'audio/x-dsd'),
  ]) {
    test('旧版 Player 的 DSD512 .$extension 原始流通过已授权的 peer 接口读取', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final paths = <String>[];
      server.listen((request) async {
        paths.add(request.uri.path);
        expect(request.headers.value('x-echo-link-direct'), '1');
        if (request.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(request).join());
          expect(body['acceptDsd'], true);
          request.response.statusCode = 415;
          request.response.write(
            jsonEncode({
              'error': {'code': 'unsupported_format'},
            }),
          );
        } else {
          expect(request.uri.queryParameters, {
            'id': '512',
            'sourceRange': '1',
          });
          request.response.write(
            jsonEncode({
              'track': {
                'streamUrl': '/echo-link/media/test',
                'fileName': 'album.$extension',
                'audio': {'mimeType': mime, 'sampleRateHz': 22579200},
              },
            }),
          );
        }
        await request.response.close();
      });
      final session = CompanionSession(
        LinkTarget.parse('http://127.0.0.1:${server.port}'),
      );
      addTearDown(session.close);
      final stream = await session.catalog.phoneStream(
        '512',
        sourceRange: true,
        acceptDsd: true,
      );
      expect(stream.mimeType, mime);
      expect(stream.track['audio']['sampleRateHz'], 22579200);
      expect(paths, [
        '/echo-link/v1/library/tracks/512/stream',
        '/echo-link/peer/v1/stream',
      ]);
    });
  }

  test('未声明 DSD 能力时拒绝旧 PC 返回的原始 DSD', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    server.listen((request) async {
      paths.add(request.uri.path);
      if (request.method == 'POST') {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        expect(body['acceptDsd'], false);
        request.response.write(
          jsonEncode({
            'streamUrl': '/echo-link/media/test',
            'mimeType': 'audio/dsf',
            'track': {'id': 'disc'},
          }),
        );
      } else {
        request.response.write(
          jsonEncode({
            'track': {
              'id': 'disc',
              'streamUrl': '/echo-link/media/test',
              'audio': {'mimeType': 'audio/x-wavpack-dsd'},
            },
          }),
        );
      }
      await request.response.close();
    });
    final session = CompanionSession(
      LinkTarget.parse('http://127.0.0.1:${server.port}'),
    );
    addTearDown(session.close);
    final unavailable = throwsA(
      isA<LinkException>().having((e) => e.code, 'code', 'unsupported_format'),
    );
    await expectLater(session.catalog.phoneStream('disc'), unavailable);
    await expectLater(
      session.catalog.stream('disc', acceptDsd: false),
      unavailable,
    );
    expect(paths, [
      '/echo-link/v1/library/tracks/disc/stream',
      '/echo-link/peer/v1/stream',
    ]);
  });

  test('旧版 Player 的 TTA 原始流只对声明支持的客户端回退', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final offers = <Object?>[];
    server.listen((request) async {
      if (request.method == 'POST') {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        offers.add(body['acceptTta']);
        request.response.statusCode = 415;
        request.response.write('{"error":{"code":"unsupported_format"}}');
      } else {
        expect(request.uri.path, '/echo-link/peer/v1/stream');
        expect(request.uri.queryParameters, {'id': 'tta', 'sourceRange': '1'});
        request.response.write(
          jsonEncode({
            'track': {
              'streamUrl': '/echo-link/media/tta',
              'fileName': 'album.tta',
              'audio': {'mimeType': 'audio/x-tta'},
              'sourceRange': {'startSeconds': 4.0, 'endSeconds': 12.0},
            },
          }),
        );
      }
      await request.response.close();
    });
    final session = CompanionSession(
      LinkTarget.parse('http://127.0.0.1:${server.port}'),
    );
    addTearDown(session.close);
    final stream = await session.catalog.phoneStream(
      'tta',
      sourceRange: true,
      acceptTta: true,
    );
    expect(stream.mimeType, 'audio/x-tta');
    expect(stream.sourceRange?.startSeconds, 4.0);
    await expectLater(
      session.catalog.phoneStream('tta', sourceRange: true),
      throwsA(isA<LinkException>().having((e) => e.status, 'status', 415)),
    );
    expect(offers, [true, null]);
  });

  test('传歌按 GPUI 会话传递原始字节，并在落盘方确认后应答', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = Uri.parse('http://127.0.0.1:${server.port}');
    const bytes = [0, 1, 255, 10];
    final methods = <String>[];
    server.listen((request) async {
      final route = '${request.method} ${request.uri.pathSegments.last}';
      methods.add(route);
      expect(request.headers.value('x-echo-link-direct'), '1');
      expect(
        request.headers.value('x-echo-link-transfer'),
        route == 'POST session' ? isNull : 'fixture-transfer',
      );
      if (route == 'GET file') {
        expect(request.uri.queryParameters['id'], 'offer');
        request.response.contentLength = bytes.length;
        request.response.add(bytes);
      } else {
        request.response.headers.contentType = ContentType.json;
        Object? body;
        if (route == 'POST upload') {
          expect(request.contentLength, bytes.length);
          expect(
            Uri.decodeComponent(
              request.headers.value('x-echo-link-file-name')!,
            ),
            '歌.flac',
          );
          expect(await request.expand((chunk) => chunk).toList(), bytes);
        } else if (request.method == 'POST') {
          body = jsonDecode(await utf8.decoder.bind(request).join());
        }
        if (route == 'POST session') {
          expect(body, {
            'version': 1,
            'name': 'Test Android',
            'maxFileBytes': 64 * 1024 * 1024 * 1024,
            'receiveReady': true,
          });
        } else if (route == 'GET session') {
          expect(request.uri.queryParameters['receiveReady'], '1');
        } else if (route == 'POST ack') {
          expect(body, {'id': 'offer', 'success': true});
        }
        request.response.write(
          jsonEncode(switch (route) {
            'POST session' => {'id': 'fixture-transfer'},
            'GET session' => {
              'items': [
                {
                  'id': 'offer',
                  'name': '歌.flac',
                  'size': bytes.length,
                  'direction': 'to-phone',
                  'state': 'queued',
                },
              ],
            },
            'POST upload' => {'saved': true},
            'POST ack' || 'DELETE session' => <String, dynamic>{},
            _ => throw StateError('Unexpected route $route'),
          }),
        );
      }
      await request.response.close();
    });
    final session = CompanionSession(LinkTarget.parse(origin.toString()));
    addTearDown(session.close);
    final transfer = await session.transfers.open(
      'Test Android',
      receiveReady: true,
    );
    final item = (await transfer.poll(receiveReady: true)).single;
    final received = await transfer
        .receive(item)
        .expand((chunk) => chunk)
        .toList();
    expect(received, bytes);
    await transfer.acknowledge(item.id, success: true);
    await session.transfers.upload(
      '歌.flac',
      bytes.length,
      Stream.value(bytes),
      session: transfer,
    );
    await transfer.end();
    expect(methods, [
      'POST session',
      'GET session',
      'GET file',
      'POST ack',
      'POST upload',
      'DELETE session',
    ]);
  });
}

class _FixtureCredentials implements LinkCredentialStore {
  final _credentials = <Uri, LinkCredential>{};

  @override
  Future<LinkCredential?> load(Uri origin) async => _credentials[origin];
  @override
  Future<void> save(Uri origin, LinkCredential credential) async =>
      _credentials[origin] = credential;
  @override
  Future<void> remove(Uri origin) async => _credentials.remove(origin);
}
