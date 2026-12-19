import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/hub/device_link_directory.dart';
import 'package:echo_mobile/features/connect/hub/link_directory.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('app.echo.platform/library');
  const pairing = 'echo://pair?host=192.168.2.10&pairingId=id&secret=fixture';
  late DeviceLinkDirectory directory;
  late Completer<bool> prompt;
  late bool granted;
  var requests = 0;
  var status = 200;
  final paths = <String>[];

  setUp(() {
    granted = false;
    prompt = Completer<bool>();
    requests = 0;
    status = 200;
    paths.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hasLocalNetworkAccess') {
        final origin = (call.arguments as Map)['origin'];
        expect(
          origin,
          anyOf(isNull, 'http://192.168.2.10:26789', 'https://music.example'),
        );
        return granted || origin == 'https://music.example';
      }
      expect(call.method, 'requestLocalNetwork');
      requests++;
      return granted = await prompt.future;
    });
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    directory = DeviceLinkDirectory(
      permissions: const AppPermissions(),
      remote: remote,
      discover: () => Stream.value([
        DiscoveredLinkDevice.fromPlatform({
          'serviceName': 'PC',
          'host': '192.168.2.10',
          'port': 26789,
          'txt': {'direct': '1', 'role': 'player'},
        }),
      ]),
      session: (target) => CompanionSession(
        target,
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/pair')) {
            return http.Response(
              '{"apiVersion":2,"clientId":"phone","accessToken":"fixture"}',
              201,
            );
          }
          return http.Response(
            '{"device":{"name":"PC"},"playback":{"state":"idle","positionMs":0,"durationMs":0}}',
            status,
          );
        }),
      ),
    );
    addTearDown(directory.dispose);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  test('搜索与配对只申请一次，授权后继续一次性配对', () async {
    directory.rescan(requestPermission: true);
    final result = directory.add(pairing);
    await pumpEventQueue();
    expect(requests, 1);
    expect(paths, isEmpty);
    expect(directory.scanning, isFalse);
    prompt.complete(true);
    expect(await result, LinkAddResult.connected);
    expect(paths, ['/echo-link/v2/pair', '/echo-link/v2/status']);
    expect(requests, 1);
  });

  test('拒绝后保留配对链接，不重复弹窗，设置授权后恢复搜索', () async {
    prompt.complete(false);
    expect(await directory.add(pairing), LinkAddResult.localNetworkDenied);
    expect(directory.permissionRequired, isTrue);
    expect(paths, isEmpty);
    directory.rescan();
    await pumpEventQueue();
    expect(directory.scanning, isFalse);
    granted = true;
    directory.restore();
    await pumpEventQueue();
    expect(directory.scanning, isTrue);
    expect(directory.permissionRequired, isFalse);
    expect(requests, 1);
  });

  test('点选电脑时重新检查权限，授权后继续直连', () async {
    granted = true;
    directory.rescan(requestPermission: true);
    await pumpEventQueue();
    expect(requests, 0);
    granted = false;
    final result = directory.connect(directory.peers.single.id);
    await pumpEventQueue();
    expect(requests, 1);
    expect(paths, isEmpty);
    prompt.complete(true);
    expect(await result, LinkAddResult.connected);
    expect(paths, ['/echo-link/v1/status']);
  });

  test('搜索中权限被撤销，拒绝后停搜，设置授权后重新搜索', () async {
    granted = true;
    directory.rescan();
    await pumpEventQueue();
    expect(directory.scanning, isTrue);
    granted = false;
    prompt.complete(false);
    expect(
      await directory.connect(directory.peers.single.id),
      LinkAddResult.localNetworkDenied,
    );
    expect(directory.scanning, isFalse);
    expect(directory.permissionRequired, isTrue);
    granted = true;
    directory.restore();
    await pumpEventQueue();
    expect(directory.permissionRequired, isFalse);
    expect(directory.scanning, isTrue);
    expect(requests, 1);
    expect(paths, isEmpty);
  });

  test('配对后首次读取失败，重试先申请权限并沿用已换取的授权', () async {
    granted = true;
    status = 503;
    expect(await directory.add(pairing), LinkAddResult.unreachable);
    status = 200;
    granted = false;
    final retry = directory.connect(directory.peers.single.id);
    await pumpEventQueue();
    expect(requests, 1);
    expect(paths, ['/echo-link/v2/pair', '/echo-link/v2/status']);
    prompt.complete(true);
    expect(await retry, LinkAddResult.connected);
    expect(await directory.add(pairing), LinkAddResult.connected);
    expect(paths, [
      '/echo-link/v2/pair',
      '/echo-link/v2/status',
      '/echo-link/v2/status',
    ]);
  });

  test('电脑拒绝访问时明确告知用户，和手机缺少权限分开处理', () async {
    granted = true;
    status = 403;
    expect(await directory.add('192.168.2.10'), LinkAddResult.accessDenied);
    expect(directory.permissionRequired, isFalse);
    expect(requests, 0);
  });

  test('确认权限前已切到另一台电脑，旧配对不再发出或报错', () async {
    final first = directory.add(pairing);
    await pumpEventQueue();
    expect(requests, 1);
    expect(
      await directory.add('https://music.example'),
      LinkAddResult.connected,
    );
    prompt.complete(true);
    expect(await first, LinkAddResult.superseded);
    expect(directory.connected?.id, 'https://music.example');
    expect(paths, ['/echo-link/v1/status']);
  });

  test('不主动申请权限的搜索和公网地址均不弹窗', () async {
    directory.rescan();
    await pumpEventQueue();
    expect(directory.scanning, isFalse);
    expect(
      await directory.add('https://music.example'),
      LinkAddResult.connected,
    );
    expect(requests, 0);
  });

  test('离开页面后到达的权限结果不会重启搜索', () async {
    directory.rescan(requestPermission: true);
    await pumpEventQueue();
    expect(requests, 1);
    directory.pause();
    prompt.complete(true);
    await pumpEventQueue();
    expect(directory.scanning, isFalse);
  });
}
