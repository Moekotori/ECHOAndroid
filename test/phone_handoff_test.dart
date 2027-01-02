import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/hub/devices_pane.dart';
import 'package:echo_mobile/features/connect/hub/hub_models.dart';
import 'package:echo_mobile/features/connect/hub/link_hub_services.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/preview/sample_link_directory.dart';
import 'package:echo_mobile/features/connect/phone_handoff.dart';
import 'package:echo_mobile/features/connect/playback_continuation.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _Directory extends SampleLinkDirectory {
  @override
  void rescan({bool requestPermission = false}) {}

  @override
  List<LinkPeer> get peers => const [
    LinkPeer(id: 'pc1', name: 'MyGO', kind: 'pc', state: PeerState.connected),
    LinkPeer(id: 'pc2', name: 'Other', kind: 'pc', state: PeerState.available),
  ];
}

class _Publication implements PhoneLibraryHost {
  Completer<void>? lookup;
  List<String>? requested;

  @override
  Future<PhoneLibraryPublication> start(
    Uri peer, {
    required int listenPort,
  }) async => PhoneLibraryPublication(
    'fixture-session-id',
    Uri.parse('http://192.168.1.72:4040'),
    'fixture-local-token',
  );

  @override
  Future<void> renew(String sessionId) async {}

  @override
  Future<void> stop(String sessionId) async {}

  @override
  Future<List<PhoneLibraryTrack>> tracks(
    String sessionId,
    List<String> trackIds,
  ) async {
    requested = trackIds;
    await lookup?.future;
    return [
      for (final id in trackIds)
        PhoneLibraryTrack(
          id: id,
          title: 'Test',
          artist: 'Artist',
          durationMs: 60000,
        ),
    ];
  }
}

void main() {
  testWidgets('遥控不发送投送指令，切歌取消在途投送，重复点按只交接一次', (t) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = t.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final host = _Publication();
    final commands = <Map<String, dynamic>>[];
    final session = CompanionSession(
      LinkTarget.parse('http://192.168.1.8:26789'),
      phoneLibraryHost: host,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/phone-library')) {
          return http.Response('{"version":1,"registered":true}', 200);
        }
        if (request.method == 'DELETE') {
          return http.Response('{"removed":true}', 200);
        }
        if (request.url.path.endsWith('/playback/command')) {
          commands.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return http.Response(
          jsonEncode({
            'device': {'id': 'pc1', 'name': 'MyGO'},
            'capabilities': {
              'phoneQueuePosition': true,
              'guardedHandoffPause': true,
              'companionPlaybackControls': true,
            },
            'playback': {
              if (commands.isNotEmpty) ...{
                'epoch': 'epoch',
                'queue': {
                  'revision': 4,
                  'currentQueueId': 'epoch.4:1',
                  'total': 1,
                },
                'track': {
                  'title': 'Test',
                  'artist': 'Artist',
                  'id': 'item-4-0',
                },
                'playbackId': 'p4',
              },
              'state': commands.isEmpty || commands.last['command'] == 'pause'
                  ? 'paused'
                  : request.url.path.endsWith('/command')
                  ? 'loading'
                  : 'playing',
              'positionMs': 5100,
              'durationMs': 60000,
            },
          }),
          200,
        );
      }),
    );
    final remote = RemoteController()..setForeground(false);
    addTearDown(() async {
      await session.phoneLibrary?.stop();
      remote.dispose();
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    final directory = _Directory();
    final settings = SettingsController();
    addTearDown(directory.dispose);
    addTearDown(settings.dispose);
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    remote.open(session, sample: false);
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.light),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: ToastHost(
            bottom: 32,
            child: Builder(
              builder: (ctx) {
                context = ctx;
                return SettingsScope(
                  settings: settings,
                  child: SingleChildScrollView(
                    child: DevicesPane(
                      directory: directory,
                      remote: remote,
                      services: LinkHubServices(phone: player),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    Future<void> step() async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 750));
      await t.pump();
    }

    await step();
    expect(remote.connectedDevice?.name, 'MyGO');
    Future<void> play(String id, int revision, {int index = 0}) async {
      sink.success({
        'trackId': id,
        'title': id,
        'artist': 'Artist',
        'playing': true,
        'buffering': false,
        'positionMs': 4200,
        'durationMs': 60000,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': false,
        'exclusive': false,
        'output': 'system',
        'queueRevision': revision,
        'queueIndex': index,
      });
      await t.pump();
    }

    for (final id in [
      'cloud:1',
      'incoming:2',
      'plugin-source:test',
      'radio:1',
      'podcast:2',
    ]) {
      await play(id, 1);
      expect(PhoneHandoff.capture(remote, player), isNull);
    }
    expect(find.byKey(const ValueKey('cast-current-to-pc')), findsNothing);
    await play('local', 2);
    await step();
    expect(find.byKey(const ValueKey('link:pc1')), findsNothing);
    expect(find.byKey(const ValueKey('link:pc2')), findsNothing);
    expect(find.text('投送当前歌曲到 MyGO'), findsOneWidget);
    await t.tap(find.text('遥控 MyGO'));
    await t.pump(const Duration(milliseconds: 300));
    expect(remote.remoteMode, isTrue);
    expect(commands, isEmpty);
    expect(calls, isEmpty);
    remote.setRemoteMode(false);
    final first = PhoneHandoff.capture(remote, player)!;
    expect(first.canSendQueue, isTrue);
    final target = find.text('投送当前歌曲到 MyGO');
    await t.ensureVisible(target);
    await t.tap(target);
    await step();
    expect(find.text('共享并投送'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('允许这台电脑浏览和播放手机曲库'),
      ),
      findsOneWidget,
    );
    await t.tap(find.text('取消'));
    await step();
    expect(commands, isEmpty);
    expect(remote.sendingHandoff, isFalse);
    await session.phoneLibrary!.start(name: 'Phone');
    host.lookup = Completer<void>();
    final stale = first.send(context);
    await t.pump();
    await play('next', 3);
    host.lookup!.complete();
    await t.pump();
    await stale;
    expect(commands, isEmpty);
    expect(calls, isEmpty);
    expect(remote.remoteMode, isFalse);

    host.lookup = Completer<void>();
    final current = PhoneHandoff.capture(remote, player)!;
    final pending = current.send(context);
    await t.pump();
    expect(remote.sendingHandoff, isTrue);
    await current.send(context);
    host.lookup!.complete();
    await t.pump();
    expect(calls, isEmpty);
    expect(remote.remoteMode, isFalse);
    await t.pump(const Duration(milliseconds: 500));
    await pending;
    expect(commands.single['command'], 'playRemoteStream');
    expect(commands.single['target'], 'pc');
    expect(commands.single['positionMs'], greaterThanOrEqualTo(4200));
    expect(calls.single.method, 'pauseHandoff');
    expect(calls.single.arguments, {'revision': 3, 'index': 0, 'id': 'next'});
    expect(remote.remoteMode, isTrue);
    expect(canContinuePcTrack(session.currentPlayback!), isFalse);
    expect(canContinuePcTrack(session.currentPlayback!, session), isTrue);
    final back = handoffQueueToPhone(session, player, () => true);
    await t.pump();
    expect(calls.last.method, 'play');
    expect(calls.last.arguments, {
      'trackId': 'next',
      'trackIds': ['next'],
      'startIndex': 0,
      'positionMs': 5100,
    });
    expect(commands, hasLength(1));
    await play('next', 4);
    await back;
    expect(commands.last, {'command': 'pause', 'playbackId': 'p4'});
    // A deep queue handoff only needs its 50 occurrences. The selected song
    // also occurs earlier. A change during publication still cancels the cast.
    remote.setRemoteMode(false);
    await play('same', 5, index: 8000);
    final reads = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      reads.add(call);
      if (call.method != 'queueSnapshot') return null;
      return {
        'revision': 5,
        'total': 10000,
        'offset': 7985,
        'items': [
          for (var i = 7985; i < 8035; i++)
            {
              'id': i == 8000 || i == 7990 ? 'same' : 'song$i',
              'durationMs': 60000,
            },
        ],
      };
    });
    host.lookup = Completer<void>();
    final queueSend = PhoneHandoff.capture(
      remote,
      player,
    )!.send(context, queue: true);
    await t.pump();
    expect(reads.single.arguments, {
      'window': true,
      'limit': 50,
      'offset': 7985,
      'expectedRevision': 5,
    });
    expect(host.requested, hasLength(50));
    expect(host.requested![5], 'same');
    expect(host.requested![15], 'same');
    expect(host.requested!.last, 'song8034');
    await play('other', 6);
    host.lookup!.complete();
    await t.pump();
    await queueSend;
    expect(commands, hasLength(2));
    expect(reads, hasLength(1));
    await t.pump(const Duration(seconds: 4));
    await t.pumpWidget(const SizedBox());
    await session.phoneLibrary!.stop();
  });
}
