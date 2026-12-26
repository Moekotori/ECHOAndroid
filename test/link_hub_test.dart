import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/hub/device_link_directory.dart';
import 'package:echo_mobile/features/connect/hub/hub_models.dart';
import 'package:echo_mobile/features/connect/hub/link_directory.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/connect/saved_link_devices.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DiscoveredLinkDevice _found(
  String name,
  int port, {
  bool direct = false,
  bool bridge = false,
}) => DiscoveredLinkDevice.fromPlatform({
  'serviceName': name,
  'host': '192.168.1.20',
  'port': port,
  'txt': {
    'deviceId': name,
    'direct': direct ? '1' : '0',
    if (bridge) ...{
      'role': 'bridge',
      'library': '1',
      'remoteControl': '0',
      'apiPath': '/echo-link/peer/v1',
    } else
      'role': 'player',
  },
});

/// 本机 HTTP 端点：`status` 为 null 时所有请求回 401。
Future<HttpServer> _pc({
  int? status = 200,
  int? Function()? responseStatus,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await request.drain<void>();
    request.response.headers.contentType = ContentType.json;
    if (request.uri.path == '/echo-link/v2/identity') {
      expect(request.headers.value('authorization'), isNull);
      expect(request.headers.value('x-echo-link-version'), '1');
      request.response.write(
        jsonEncode({
          'apiVersion': 2,
          'deviceId': 'pc-1',
          'role': 'player',
          'direct': true,
        }),
      );
      await request.response.close();
      return;
    }
    final result = responseStatus == null ? status : responseStatus();
    if (result != 200) {
      request.response.statusCode = result ?? 401;
      request.response.write(jsonEncode({'error': 'unauthorized'}));
    } else {
      request.response.write(
        jsonEncode({
          'device': {'id': 'pc-1', 'name': '书房 PC'},
          'playback': {
            'state': 'paused',
            'positionMs': 1000,
            'durationMs': 5000,
            'track': {'title': 'One', 'artist': 'Two'},
          },
        }),
      );
    }
    await request.response.close();
  });
  return server;
}

/// 内存里的配对凭据，代替 Keystore / 钥匙串。
class _Credentials implements LinkCredentialStore {
  final byOrigin = <String, LinkCredential>{};
  Completer<void>? loading;

  @override
  Future<LinkCredential?> load(Uri origin) async {
    await loading?.future;
    return byOrigin[origin.origin];
  }

  @override
  Future<void> save(Uri origin, LinkCredential credential) async =>
      byOrigin[origin.origin] = credential;

  @override
  Future<void> remove(Uri origin) async => byOrigin.remove(origin.origin);
}

/// 一个确定没有服务在听的本机端口。
Future<int> _closedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _until(RemoteController remote, bool Function() ready) async {
  if (ready()) return;
  final done = Completer<void>();
  void check() {
    if (ready() && !done.isCompleted) done.complete();
  }

  remote.addListener(check);
  try {
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    remote.removeListener(check);
  }
}

void main() {
  test('发现结果按角色分为待配对、直连和只读曲库', () async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final feed = StreamController<List<DiscoveredLinkDevice>>();
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: CompanionSession.new,
      discover: () => feed.stream,
    );
    addTearDown(directory.dispose);
    directory.rescan();
    expect(directory.scanning, isTrue);
    feed.add([
      _found('New PC', 1),
      _found('Open PC', 2, direct: true),
      _found('Bridge', 3, direct: true, bridge: true),
    ]);
    await pumpEventQueue();
    final byName = {for (final p in directory.peers) p.name: p};
    expect(byName['New PC']!.state, PeerState.discovered);
    expect(byName['Open PC']!.state, PeerState.available);
    expect(byName['Bridge']!.libraryOnly, isTrue);
    directory.pause();
    expect(directory.scanning, isFalse);
    await feed.close();
  });

  test('手动地址直连后成为已连接设备，断开后回到未连接', () async {
    final server = await _pc();
    addTearDown(() => server.close(force: true));
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: CompanionSession.new,
    );
    addTearDown(directory.dispose);
    final result = await directory.add('127.0.0.1:${server.port}');
    expect(result, LinkAddResult.connected);
    final connected = directory.connected!;
    expect(connected.name, '书房 PC');
    expect(connected.paired, isFalse);
    expect(remote.connectedPlayback?.title, 'One');
    directory.disconnect(connected.id);
    expect(directory.connected, isNull);
    expect(remote.hasSession, isFalse);
  });

  test('手动地址首次直连失败后，点离线卡片立即重试', () async {
    var status = 503;
    final server = await _pc(responseStatus: () => status);
    addTearDown(() => server.close(force: true));
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: CompanionSession.new,
    );
    addTearDown(directory.dispose);
    expect(
      await directory.add('127.0.0.1:${server.port}'),
      LinkAddResult.unreachable,
    );
    final peer = directory.peers.single;
    expect(peer.state, PeerState.offline);
    status = 200;
    expect(await directory.connect(peer.id), LinkAddResult.connected);
    expect(directory.connected?.name, '书房 PC');
  });

  test('切换电脑后旧请求静默结束，不影响新电脑', () async {
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final delayed = Completer<http.Response>();
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: (target) => CompanionSession(
        target,
        client: MockClient((request) async {
          if (request.url.port == 1111) return delayed.future;
          return http.Response(
            '{"device":{"name":"PC 2"},"playback":{"state":"idle","positionMs":0,"durationMs":0}}',
            200,
          );
        }),
      ),
    );
    addTearDown(directory.dispose);
    final previous = directory.add('127.0.0.1:1111');
    await pumpEventQueue();
    expect(remote.busy, isTrue);
    expect(await directory.add('127.0.0.1:2222'), LinkAddResult.connected);
    delayed.complete(http.Response('{}', 401));
    expect(await previous, LinkAddResult.superseded);
    await pumpEventQueue();
    expect(directory.connected?.name, 'PC 2');
    expect(remote.hasError, isFalse);
  });

  test('直连失败后恢复搜索，重复公告不会让设备卡重新转圈', () async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final feed = StreamController<List<DiscoveredLinkDevice>>.broadcast();
    addTearDown(feed.close);
    final pc = _found('书房 PC', 26789, direct: true);
    var attempts = 0;
    final directory = DeviceLinkDirectory(
      remote: remote,
      discover: () => feed.stream,
      session: (target) => CompanionSession(
        target,
        client: MockClient((_) async {
          attempts++;
          return http.Response('{}', 503);
        }),
      ),
    );
    addTearDown(directory.dispose);
    directory.rescan();
    feed.add([pc]);
    await pumpEventQueue();
    expect(
      await directory.connect(directory.peers.single.id),
      LinkAddResult.unreachable,
    );

    // 设备页在提示失败后马上恢复搜索，NSD 先发空列表再回报原电脑。
    directory.rescan();
    feed.add([]);
    feed.add([pc]);
    await pumpEventQueue();
    feed.add([pc, _found('另一台', 26790)]);
    await pumpEventQueue();
    expect(attempts, 1);
    expect(
      directory.peers.singleWhere((p) => p.name == pc.name).state,
      PeerState.offline,
    );
  });

  test('电脑连不上后设备卡不再显示旧会话为已连接', () async {
    var status = 200;
    final server = await _pc(responseStatus: () => status);
    addTearDown(() => server.close(force: true));
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: CompanionSession.new,
    );
    addTearDown(directory.dispose);
    expect(
      await directory.add('127.0.0.1:${server.port}'),
      LinkAddResult.connected,
    );
    status = 503;
    final failed = Completer<void>();
    void listener() {
      if (remote.hasError && !failed.isCompleted) failed.complete();
    }

    remote.addListener(listener);
    addTearDown(() => remote.removeListener(listener));
    remote.refresh();
    await failed.future.timeout(const Duration(seconds: 2));
    expect(directory.connected, isNull);
    expect(directory.peers.single.state, PeerState.offline);
  });

  test('重启后按保存的地址直接续连，显式断开后不再续连', () async {
    final server = await _pc();
    addTearDown(() => server.close(force: true));
    final settings = SettingsController();
    addTearDown(settings.dispose);
    final saved = SavedLinkDevices(settings);

    // 每次「启动」是一组新的会话控制器和目录，只有设置跨重启保留。
    (RemoteController, DeviceLinkDirectory) launch() {
      final remote = RemoteController()..setForeground(false);
      addTearDown(remote.dispose);
      final directory = DeviceLinkDirectory(
        remote: remote,
        session: CompanionSession.new,
        saved: saved,
      );
      addTearDown(directory.dispose);
      return (remote, directory);
    }

    final (firstRemote, first) = launch();
    first.restore();
    expect(firstRemote.hasSession, isFalse, reason: '没有保存过设备时不连接');
    expect(
      await first.add('127.0.0.1:${server.port}'),
      LinkAddResult.connected,
    );
    saved.remember(firstRemote.companion!);

    // 没有局域网发现，也没有打开互联页。
    final (secondRemote, second) = launch();
    second.restore();
    await _until(secondRemote, () => secondRemote.connectedDevice != null);
    expect(second.connected?.name, '书房 PC');
    expect(secondRemote.connectedPlayback?.title, 'One');

    second.disconnect(second.connected!.id);
    final (thirdRemote, third) = launch();
    third.restore();
    expect(thirdRemote.hasSession, isFalse);
    expect(third.peers.single.state, PeerState.offline);
  });

  test('续连时电脑还没开：保持离线不要求配对，电脑上线后同一会话连上', () async {
    var status = 503;
    final server = await _pc(responseStatus: () => status);
    addTearDown(() => server.close(force: true));
    final origin = Uri.parse('http://127.0.0.1:${server.port}');
    final settings = SettingsController(
      initial: {
        'linkSavedDevices': jsonEncode([
          SavedLinkDevice(origin, '书房 PC', LinkRole.player, false).toJson(),
        ]),
      },
    );
    addTearDown(settings.dispose);
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final feed = StreamController<List<DiscoveredLinkDevice>>();
    addTearDown(feed.close);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: CompanionSession.new,
      saved: SavedLinkDevices(settings),
      discover: () => feed.stream,
    );
    addTearDown(directory.dispose);

    directory.restore();
    final session = remote.companion;
    await _until(remote, () => remote.hasError);
    expect(remote.requiresPairing, isFalse);
    expect(directory.peers.single.state, PeerState.offline);

    // 电脑启动后出现在局域网里，原会话立即重读。
    status = 200;
    directory.rescan();
    feed.add([
      DiscoveredLinkDevice.fromPlatform({
        'serviceName': '书房 PC',
        'host': '127.0.0.1',
        'port': server.port,
        'txt': {'direct': '1', 'role': 'player'},
      }),
    ]);
    await _until(remote, () => remote.connectedDevice != null);
    expect(remote.companion, same(session));
    expect(directory.connected?.name, '书房 PC');
  });

  test('电脑要求授权时提示配对，过期配对链接单独报告', () async {
    var requests = 0;
    final server = await _pc(
      responseStatus: () {
        requests++;
        return 401;
      },
    );
    addTearDown(() => server.close(force: true));
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: CompanionSession.new,
    );
    addTearDown(directory.dispose);
    expect(
      await directory.add('127.0.0.1:${server.port}'),
      LinkAddResult.needsPairing,
    );
    final link = Uri(
      scheme: 'echo',
      host: 'pair',
      queryParameters: {
        'host': '127.0.0.1',
        'port': '${server.port}',
        'pairingId': 'old',
        'secret': 'expired',
      },
    );
    expect(await directory.add(link.toString()), LinkAddResult.pairingRejected);
    expect(await directory.add(link.toString()), LinkAddResult.pairingRejected);
    expect(requests, 2, reason: '首次直连与配对各一次，不重发已拒绝的一次性链接');
    expect(await directory.add('::not an address'), LinkAddResult.invalid);
  });

  test('电脑换了 IP：启动续连失败后搜局域网，按设备 ID 找回并带着凭据搬到新地址', () async {
    final server = await _pc();
    addTearDown(() => server.close(force: true));
    final oldOrigin = Uri.parse('http://127.0.0.1:${await _closedPort()}');
    final newOrigin = Uri.parse('http://127.0.0.1:${server.port}');
    final credentials = _Credentials();
    const credential = LinkCredential(
      token: 'secret',
      authorization: LinkAuthorization.paired,
      clientId: 'phone',
    );
    await credentials.save(oldOrigin, credential);
    final settings = SettingsController(
      initial: {
        'linkSavedDevices': jsonEncode([
          SavedLinkDevice(
            oldOrigin,
            '书房 PC',
            LinkRole.player,
            true,
            deviceId: 'pc-1',
          ).toJson(),
        ]),
        'linkAutoReconnect': true,
      },
    );
    addTearDown(settings.dispose);
    final saved = SavedLinkDevices(settings, credentials: credentials);
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final feed = StreamController<List<DiscoveredLinkDevice>>();
    addTearDown(feed.close);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: (target) => CompanionSession(target, credentials: credentials),
      saved: saved,
      discover: () => feed.stream,
    );
    addTearDown(directory.dispose);

    // 局域网里同一台电脑（同一设备 ID）出现在新端口上，需要授权。
    feed.add([
      DiscoveredLinkDevice.fromPlatform({
        'serviceName': 'ECHO',
        'host': '127.0.0.1',
        'port': server.port,
        'txt': {'deviceId': 'pc-1', 'direct': '0', 'role': 'player'},
      }),
    ]);
    directory.restore();
    expect(remote.companion?.target.origin, oldOrigin);
    await _until(remote, () => remote.connectedDevice != null);

    expect(remote.companion?.target.origin, newOrigin);
    expect(saved.entries.single.origin, newOrigin);
    expect(saved.entries.single.deviceId, 'pc-1');
    expect(credentials.byOrigin.keys, [newOrigin.origin]);
    expect(credentials.byOrigin[newOrigin.origin]?.token, 'secret');
    // 设备列表里只有一行，不会多出一台「待配对」的同名电脑。
    expect(directory.peers.single.state, PeerState.connected);
  });

  test('地址冲突和切换电脑都不会让旧迁移覆盖已保存的设备', () async {
    final original = _found('PC A', 1111);
    final other = _found('PC B', 2222);
    final settings = SettingsController(
      initial: {
        'linkSavedDevices': jsonEncode([
          for (final pc in [original, other])
            SavedLinkDevice(
              pc.origin,
              pc.name,
              pc.role,
              true,
              deviceId: pc.id,
            ).toJson(),
        ]),
      },
    );
    addTearDown(settings.dispose);
    final credentials = _Credentials();
    for (final pc in [original, other]) {
      await credentials.save(
        pc.origin,
        LinkCredential(token: pc.id, authorization: LinkAuthorization.paired),
      );
    }
    final saved = SavedLinkDevices(settings, credentials: credentials);
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final feed = StreamController<List<DiscoveredLinkDevice>>();
    addTearDown(feed.close);
    final directory = DeviceLinkDirectory(
      remote: remote,
      saved: saved,
      discover: () => feed.stream,
      session: (target) => CompanionSession(
        target,
        client: MockClient(
          (_) async => http.Response(
            '{"device":{"name":"PC C"},"playback":{"state":"idle","positionMs":0,"durationMs":0}}',
            200,
          ),
        ),
      ),
    );
    addTearDown(directory.dispose);
    directory.rescan();
    feed.add([_found('PC A', 2222)]);
    await pumpEventQueue();
    expect(remote.hasSession, isFalse);
    final conflict = directory.peers.singleWhere(
      (p) => p.id == other.origin.toString(),
    );
    expect(conflict.name, 'PC A');
    expect(conflict.paired, isFalse);
    expect(conflict.state, PeerState.discovered);
    expect(await directory.connect(conflict.id), LinkAddResult.needsPairing);
    expect(
      await directory.add('192.168.1.20:2222'),
      LinkAddResult.needsPairing,
    );
    expect(remote.hasSession, isFalse);
    expect(credentials.byOrigin[other.origin.origin]?.token, 'PC B');
    final loading = credentials.loading = Completer<void>();
    feed.add([_found('PC A', 3333)]);
    await pumpEventQueue();
    expect(await directory.add('192.168.1.20:4444'), LinkAddResult.connected);
    loading.complete();
    await pumpEventQueue();
    expect(directory.connected?.name, 'PC C');
    expect(saved.entries.map((e) => e.origin), [original.origin, other.origin]);
    expect(credentials.byOrigin.keys, [
      original.origin.origin,
      other.origin.origin,
    ]);
  });

  for (final reason in [
    'identity',
    'role',
    'blocked',
    'offline',
    'unauthorized',
    'status',
  ]) {
    test('换地址验证失败保留旧记录和凭据 $reason', () async {
      final old = _found('Office', 1111);
      final moved = _found('Office', 3333, direct: true);
      final credentials = _Credentials();
      await credentials.save(
        old.origin,
        const LinkCredential(
          token: 'office',
          authorization: LinkAuthorization.paired,
        ),
      );
      final settings = SettingsController(
        initial: {
          'linkAutoReconnect': false,
          'linkSavedDevices': jsonEncode([
            SavedLinkDevice(
              old.origin,
              'Office',
              LinkRole.player,
              true,
              deviceId: old.id,
            ).toJson(),
          ]),
        },
      );
      addTearDown(settings.dispose);
      final saved = SavedLinkDevices(settings, credentials: credentials);
      final remote = RemoteController()..setForeground(false);
      addTearDown(remote.dispose);
      final feed = StreamController<List<DiscoveredLinkDevice>>();
      addTearDown(feed.close);
      var authenticated = 0;
      final directory = DeviceLinkDirectory(
        remote: remote,
        saved: saved,
        discover: () => feed.stream,
        session: (target) => CompanionSession(
          target,
          credentials: credentials,
          client: MockClient((request) async {
            if (request.url.path.endsWith('/identity')) {
              expect(request.headers['authorization'], isNull);
              if (reason == 'blocked') return http.Response('{}', 403);
              return http.Response(
                jsonEncode({
                  'apiVersion': 2,
                  'direct': true,
                  'deviceId': reason == 'identity' ? 'Other' : old.id,
                  'role': reason == 'role' ? 'bridge' : 'player',
                }),
                200,
              );
            }
            authenticated++;
            expect(request.headers['authorization'], 'Bearer office');
            if (reason == 'offline') throw http.ClientException('unreachable');
            if (reason == 'unauthorized') return http.Response('{}', 401);
            return http.Response(
              jsonEncode({
                'device': {'id': 'Other', 'name': 'Other'},
                'playback': {
                  'state': 'paused',
                  'positionMs': 0,
                  'durationMs': 8,
                },
              }),
              200,
            );
          }),
        ),
      );
      addTearDown(directory.dispose);
      directory.rescan();
      feed.add([moved]);
      await pumpEventQueue();
      final result = await directory.connect(directory.peers.single.id);
      expect(
        result,
        reason == 'offline'
            ? LinkAddResult.unreachable
            : LinkAddResult.needsPairing,
      );
      expect(
        authenticated,
        ['identity', 'role', 'blocked'].contains(reason) ? 0 : 1,
      );
      expect(saved.entries.single.origin, old.origin);
      expect(credentials.byOrigin.keys, [old.origin.origin]);
      expect(remote.hasSession, isFalse);
    });
  }

  test('已保存的电脑换了地址时并进原来那一行，点一下即连，无需重新配对', () async {
    final server = await _pc();
    addTearDown(() => server.close(force: true));
    final oldOrigin = Uri.parse('http://127.0.0.1:${await _closedPort()}');
    final credentials = _Credentials();
    await credentials.save(
      oldOrigin,
      const LinkCredential(
        token: 'secret',
        authorization: LinkAuthorization.paired,
      ),
    );
    final settings = SettingsController(
      initial: {
        'linkSavedDevices': jsonEncode([
          SavedLinkDevice(
            oldOrigin,
            '书房 PC',
            LinkRole.player,
            true,
            deviceId: 'pc-1',
          ).toJson(),
        ]),
        // 上次显式断开过：不自动连，但列表里仍可一点即连。
        'linkAutoReconnect': false,
      },
    );
    addTearDown(settings.dispose);
    final saved = SavedLinkDevices(settings, credentials: credentials);
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final feed = StreamController<List<DiscoveredLinkDevice>>();
    addTearDown(feed.close);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: (target) => CompanionSession(target, credentials: credentials),
      saved: saved,
      discover: () => feed.stream,
    );
    addTearDown(directory.dispose);

    directory.rescan();
    feed.add([
      DiscoveredLinkDevice.fromPlatform({
        'serviceName': 'ECHO',
        'host': '127.0.0.1',
        'port': server.port,
        'txt': {'deviceId': 'pc-1', 'direct': '0', 'role': 'player'},
      }),
    ]);
    await pumpEventQueue();
    expect(remote.hasSession, isFalse);
    final row = directory.peers.single;
    expect(row.state, PeerState.available);
    expect(row.paired, isTrue);
    expect(row.address, '127.0.0.1:${server.port}');

    expect(await directory.connect(row.id), LinkAddResult.connected);
    expect(saved.entries.single.origin.port, server.port);
  });
}
