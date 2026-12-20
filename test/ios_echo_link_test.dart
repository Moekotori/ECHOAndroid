import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/link_song_actions.dart';
import 'package:echo_mobile/features/connect/link_transfers_page.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/connect/hub/device_link_directory.dart';
import 'package:echo_mobile/features/connect/hub/link_device_page.dart';
import 'package:echo_mobile/features/connect/hub/link_hub_page.dart';
import 'package:echo_mobile/features/library/device_library_sources.dart';
import 'package:echo_mobile/features/library/library_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _FolderLibrary implements LocalMusicLibrary {
  @override
  Stream<LocalScanSnapshot> get scanProgress => const Stream.empty();

  @override
  Future<LocalTrackPage> tracks({
    String query = '',
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 50,
  }) async => const LocalTrackPage(tracks: [], totalCount: 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LinkPlayback implements LocalPlayback {
  final snapshots = StreamController<LocalPlaybackSnapshot>.broadcast();

  @override
  Stream<LocalPlaybackSnapshot> get state => snapshots.stream;

  @override
  Future<void> playLinkQueue(List<LocalLinkTrack> tracks, {
    Map<String, Object?>? continuation,
  }) async {
    final track = tracks.single;
    snapshots.add(
      LocalPlaybackSnapshot(
        trackId: 'native-${track.trackId}',
        linkTrackId: track.trackId,
        linkSourceKey: track.sourceKey,
        title: track.title,
        duration: track.duration,
        playing: true,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('an expired receiver returns to the start action', (
    tester,
  ) async {
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    var polls = 0;
    var starts = 0;
    final session = CompanionSession(
      LinkTarget.parse('192.168.1.2'),
      client: MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('/status')) {
          return _transferReply(_transferPcStatus);
        }
        expect(request.url.path, '/echo-link/v1/transfers/session');
        return switch (request.method) {
          'POST' => _transferReply({'id': 'receiver-${++starts}'}),
          'GET' when ++polls == 2 => _transferReply({
            'error': {'code': 'song_transfer_session_unavailable'},
          }, 410),
          'GET' => _transferReply({'items': []}),
          'DELETE' => _transferReply({}),
          _ => throw StateError('Unexpected method ${request.method}'),
        };
      }),
    );
    remote.open(session, sample: false);
    await tester.pumpWidget(
      MaterialApp(
        home: LinkTransfersPage(
          remote: remote,
          session: session,
          library: null,
        ),
      ),
    );
    await tester.pump();
    final start = find.byIcon(Icons.download);
    final cancel = find.byType(TextButton);
    await tester.tap(start);
    await tester.pump();
    expect(starts, 1);
    expect(cancel, findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    // 等待接收那一块淡出、开始接收淡入。
    await tester.pump(const Duration(milliseconds: 400));
    expect(cancel, findsNothing);
    await tester.tap(start);
    await tester.pump();
    expect(cancel, findsOneWidget);
    expect(starts, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a send action for the previous PC cannot open a local file', (
    tester,
  ) async {
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    CompanionSession session(String host) => CompanionSession(
      LinkTarget.parse(host),
      songStorage: const EchoSongStorage(),
      client: MockClient.streaming((request, _) async {
        expect(request.url.path, '/echo-link/v1/status');
        return _transferReply(_transferPcStatus);
      }),
    );
    final original = session('192.168.1.2');
    final current = session('192.168.1.3');
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await tester.runAsync(() async {
      remote.open(original, sample: false);
      await original.connect();
      remote.open(current, sample: false);
      await current.connect();
      await Future<void>.delayed(Duration.zero);
    });
    expect(remote.companion, same(current));
    expect(remote.connectedDevice, isNotNull);

    const files = MethodChannel('app.echo.platform/link/song-files');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(files, (call) async {
      fail('An obsolete send action opened a song: ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));
    await expectLater(
      sendLocalTrack(
        tester.element(find.byType(Scaffold)),
        remote,
        'song',
        expectedSession: original,
      ),
      throwsA(isA<LinkException>()),
    );
  });

  testWidgets('web remote and big screen open through the system browser', (
    tester,
  ) async {
    const channel = MethodChannel('app.echo.platform/links');
    final messenger = tester.binding.defaultBinaryMessenger;
    final urls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'open');
      urls.add(call.arguments['url'] as String);
      return urls.length == 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final origin = Uri.parse('http://192.168.1.2:26789');
    const platform = EchoLinkPlatform();
    expect(await platform.openWebPage(origin, bigScreen: false), isTrue);
    expect(await platform.openWebPage(origin, bigScreen: true), isFalse);
    expect(urls, [
      'http://192.168.1.2:26789/echo-link/v2/remote',
      'http://192.168.1.2:26789/echo-link/v2/big-screen',
    ]);
  });

  testWidgets('切换电脑后旧详情不显示新电脑的曲目和遥控', (tester) async {
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    CompanionSession session(LinkTarget target) => CompanionSession(
      target,
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'device': {'name': target.origin.port == 26789 ? 'PC A' : 'PC B'},
            'playback': {
              'state': 'paused',
              'positionMs': 1500,
              'durationMs': 8000,
              'track': {
                'title': 'Track ${target.origin.port}',
                'artist': 'Artist',
              },
            },
          }),
          200,
        ),
      ),
    );
    final directory = DeviceLinkDirectory(remote: remote, session: session);
    addTearDown(directory.dispose);
    remote.open(session(LinkTarget.parse('192.168.1.2:26789')), sample: false);
    await tester.pump();
    final oldDevice = directory.connected!;
    await tester.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.light),
        home: LinkDevicePage(
          peer: oldDevice,
          directory: directory,
          remote: remote,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Track 26789'), findsOneWidget);

    remote.open(session(LinkTarget.parse('192.168.1.2:26790')), sample: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(directory.connected?.name, 'PC B');
    expect(find.text('Track 26790'), findsNothing);
    expect(find.text('PC A'), findsWidgets);
    expect(find.textContaining('192.168.1.2:26789'), findsOneWidget);
  });

  for (final role in LinkRole.values) {
    testWidgets('没有本机播放时，$role 按角色处理点歌', (tester) async {
      final commands = <Object?>[];
      final client = MockClient((request) async {
        final path = request.url.path;
        final status = {
          'device': {'name': 'PC'},
          'playback': {'state': 'stopped', 'positionMs': 0, 'durationMs': 0},
        };
        if (path.endsWith('/command')) commands.add(jsonDecode(request.body));
        final payload = switch (path) {
          '/echo-link/v1/status' || '/echo-link/v1/playback/command' => status,
          '/echo-link/peer/v1/device' => {
            'device': {'name': 'Bridge'},
            'capabilities': {'playbackControl': false},
          },
          '/echo-link/peer/v1/catalog' => {
            'catalog': {
              'page': 1,
              'pageSize': 50,
              'total': 1,
              'entries': [
                {'id': 'one', 'title': 'One', 'kind': 'track', 'canPlay': true},
              ],
            },
          },
          _ => throw StateError('Unexpected route $path'),
        };
        return http.Response(jsonEncode(payload), 200);
      });
      final session = CompanionSession(
        LinkTarget.discovered(Uri.parse('http://192.168.1.2:26789'), role),
        client: client,
      );
      final remote = RemoteController(pcOutputOnly: true)..setForeground(false);
      addTearDown(remote.dispose);
      remote.open(session, sample: false);
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          theme: echoTheme(Brightness.light),
          home: PcCatalogPage(remote: remote, session: session),
        ),
      );
      await tester.pump();
      expect(find.text('One'), findsOneWidget);
      await tester.tap(find.text('One'));
      await tester.pump();
      if (role == LinkRole.player) {
        expect(commands.single, {
          'command': 'queueReplace',
          'output': 'pc',
          'trackIds': ['one'],
          'startIndex': 0,
        });
      } else {
        expect(commands, isEmpty);
        expect(tester.widget<ListTile>(find.byType(ListTile)).onTap, isNull);
      }
    });
  }

  for (final native in [true, false]) {
    testWidgets('曲库文件夹直接显示电脑目录并可下钻点歌（原生曲库 $native）', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 页面转场是 Cupertino 滑入（500 ms），多等一帧让上一页下台。
      Future<void> finishTransition() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
      }

      const rootId = 'root:music';
      const childId = 'node:concerts';
      final requests = <(String?, String?, String?)>[];
      final commands = <Object?>[];
      const status = {
        'device': {'name': 'PC'},
        'playback': {'state': 'stopped', 'positionMs': 0, 'durationMs': 0},
      };
      CompanionSession makeSession(LinkTarget target) => CompanionSession(
        target,
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/status') || path.endsWith('/command')) {
            if (path.endsWith('/command')) {
              commands.add(jsonDecode(request.body));
            }
            return http.Response(jsonEncode(status), 200);
          }
          expect(path, '/echo-link/peer/v1/catalog');
          final query = request.url.queryParameters;
          final scope = (query['kind'], query['parentKind'], query['parentId']);
          requests.add(scope);
          final entries = switch (scope) {
            ('folders', null, null) => [
              {'id': rootId, 'kind': 'folder', 'title': 'PC Music'},
            ],
            ('folders', 'folder', rootId) => [
              {'id': childId, 'kind': 'folder', 'title': 'Concerts'},
            ],
            ('songs', 'folder', childId) => [
              {
                'id': 'live',
                'kind': 'track',
                'title': 'Live Set',
                'canPlay': true,
              },
            ],
            _ => <Map<String, Object>>[],
          };
          return http.Response(
            jsonEncode({
              'catalog': {
                'page': 1,
                'pageSize': 50,
                'total': entries.length,
                'entries': entries,
              },
            }),
            200,
          );
        }),
      );
      final remote = RemoteController(pcOutputOnly: true)..setForeground(false);
      addTearDown(remote.dispose);
      final player = PlayerController();
      addTearDown(player.dispose);
      const channel = MethodChannel('app.echo.platform/library');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'collection') return null;
        expect(call.arguments['kind'], 'folders');
        return {
          'total': 1,
          'entries': [
            {'id': 'phone', 'title': 'Phone Music', 'subtitle': '', 'count': 2},
          ],
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      remote.open(
        makeSession(LinkTarget.parse('192.168.1.2:26789')),
        sample: false,
      );
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          theme: echoTheme(Brightness.light),
          home: ConnectedDevice(
            name: 'PC',
            sample: false,
            controller: remote,
            child: PlayerScope(
              player: player,
              child: Scaffold(
                body: native
                    ? DeviceLibrarySources(
                        library: _FolderLibrary(),
                        remote: remote,
                      )
                    : LibraryPage(catalog: SampleLibrary()),
              ),
            ),
          ),
        ),
      );
      await finishTransition();
      expect(requests, isEmpty);
      await tester.ensureVisible(find.text('文件夹'));
      await tester.tap(find.text('文件夹'));
      await finishTransition();
      final localFolder = native ? 'Phone Music' : 'Music/Debussy';
      expect(find.text('PC Music'), findsOneWidget);
      expect(find.text(localFolder), findsOneWidget);
      await tester.tap(find.text('PC Music'));
      await finishTransition();
      await tester.tap(find.widgetWithText(ChoiceChip, '文件夹'));
      await tester.pump();
      await tester.tap(find.text('Concerts'));
      await finishTransition();
      await tester.tap(find.text('Live Set'));
      await tester.pump();

      expect(requests, [
        ('folders', null, null),
        ('songs', 'folder', rootId),
        ('folders', 'folder', rootId),
        ('songs', 'folder', childId),
      ]);
      expect(commands.single, {
        'command': 'queueReplace',
        'output': 'pc',
        'trackIds': ['live'],
        'startIndex': 0,
      });
      await tester.pageBack();
      await finishTransition();
      await tester.pageBack();
      await finishTransition();
      remote.disconnect();
      await tester.pump();
      expect(find.text('PC Music'), findsNothing);
      expect(find.text(localFolder), findsOneWidget);
    });
  }

  testWidgets('电脑曲库滚动时自动续页并在末页停止', (tester) async {
    final pages = <int>[];
    final session = CompanionSession(
      LinkTarget.discovered(
        Uri.parse('http://192.168.1.2:26789'),
        LinkRole.libraryOnly,
      ),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/device')) {
          return http.Response(
            '{"device":{"name":"PC"},"capabilities":{"playbackControl":false}}',
            200,
          );
        }
        final page = int.parse(request.url.queryParameters['page']!);
        pages.add(page);
        return http.Response(
          jsonEncode({
            'catalog': {
              'page': page,
              'pageSize': 20,
              'total': 41,
              'entries': [
                for (var i = (page - 1) * 20; i < page * 20 && i < 41; i++)
                  {'id': '$i', 'title': 'Track $i', 'kind': 'track'},
              ],
            },
          }),
          200,
        );
      }),
    );
    final remote = RemoteController(pcOutputOnly: true)..setForeground(false);
    addTearDown(remote.dispose);
    remote.open(session, sample: false);
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: PcCatalogPage(remote: remote, session: session),
      ),
    );
    await tester.pumpAndSettle();
    expect(pages, [1]);

    final position = tester
        .widget<ListView>(find.byType(ListView))
        .controller!
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(pages, [1, 2]);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(pages, [1, 2, 3]);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Track 40'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    expect(pages, [1, 2, 3]);
  });

  testWidgets('手机点播沿用曲库封面且不提示后续曲目失败', (tester) async {
    final session = CompanionSession(
      LinkTarget.discovered(
        Uri.parse('http://192.168.1.2:26789'),
        LinkRole.player,
      ),
      client: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/two/stream')) {
          return http.Response('{"error":"track_not_found"}', 404);
        }
        return http.Response(
          jsonEncode(switch (path) {
            '/echo-link/v1/status' => {
              'device': {'name': 'PC'},
              'playback': {
                'state': 'stopped',
                'positionMs': 0,
                'durationMs': 0,
              },
            },
            '/echo-link/peer/v1/catalog' => {
              'catalog': {
                'page': 1,
                'pageSize': 50,
                'total': 2,
                'entries': [
                  {
                    'id': 'one',
                    'title': 'One',
                    'kind': 'track',
                    'canPlay': true,
                    'coverId': 'one-cover',
                  },
                  {
                    'id': 'two',
                    'title': 'Two',
                    'kind': 'track',
                    'canPlay': true,
                  },
                ],
              },
            },
            '/echo-link/v1/library/tracks/one/stream' => {
              'streamUrl': '/echo-link/media/example',
              'track': {'title': 'One', 'durationMs': 10000},
            },
            '/echo-link/peer/v1/thumb' => {
              'image': {'mime': 'image/png', 'bytes': 'AQID'},
            },
            _ => throw StateError('Unexpected route $path'),
          }),
          200,
        );
      }),
    );
    final playback = _LinkPlayback();
    final phone = PlayerController(playback: playback);
    final remote = RemoteController()..setForeground(false);
    addTearDown(playback.snapshots.close);
    addTearDown(phone.dispose);
    addTearDown(remote.dispose);
    remote.open(session, sample: false);
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: PcCatalogPage(remote: remote, session: session, phone: phone),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    expect(phone.track?.title, 'One');
    expect(await phone.track!.cover.loadBytes!(320), [1, 2, 3]);
    expect(find.text('Played the tracks that could be loaded.'), findsNothing);
  });

  testWidgets('iPhone 正式入口发现电脑，曲库未连接时回到互联', (tester) async {
    const discovery = EventChannel('app.echo.platform/link/discovery');
    final messenger = tester.binding.defaultBinaryMessenger;
    var scans = 0;
    var cancellations = 0;
    messenger.setMockStreamHandler(
      discovery,
      MockStreamHandler.inline(
        onListen: (_, events) {
          scans++;
          events.success([
            {
              'serviceName': 'Nearby PC',
              'host': '192.168.1.2',
              'port': 26789,
              'txt': {'deviceId': 'pc', 'direct': '0', 'role': 'player'},
            },
          ]);
        },
        onCancel: (_) => cancellations++,
      ),
    );
    addTearDown(() => messenger.setMockStreamHandler(discovery, null));
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
    }

    await tester.pumpWidget(const EchoApp());
    await step();
    final page = tester.widget<LinkHubPage>(find.byType(LinkHubPage));
    expect(page.directory, isA<DeviceLinkDirectory>());
    expect(page.remote.pcOutputOnly, isTrue);
    expect(
      PlayerScope.read(tester.element(find.byType(LinkHubPage))).track,
      isNull,
    );
    expect(find.text('Nearby PC'), findsOneWidget);
    expect(scans, 1);

    await tester.tap(find.bySemanticsLabel('曲库'));
    await step();
    expect(cancellations, 1);
    await tester.tap(find.text('连接 Echo Link'));
    await step();
    expect(scans, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(cancellations, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

const _transferPcStatus = {
  'device': {'name': 'PC'},
  'playback': {'state': 'paused', 'positionMs': 0, 'durationMs': 1000},
};

http.StreamedResponse _transferReply(Object body, [int status = 200]) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status);
