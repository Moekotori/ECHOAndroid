import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/preview/sample_remote.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/link_collection_sync_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class Active extends RemoteController {
  Active(this.companion);
  @override
  final CompanionSession companion;
  @override
  final LinkDevice connectedDevice = LinkDevice.fromJson(
    {
      'device': {'id': 'pc-a', 'name': 'PC'},
      'capabilities': {'collectionSync': 2},
    },
    LinkRole.player,
    LinkAuthorization.paired,
  );
}

void main() {
  test(
    'only older PCs missing the cursor can silently truncate 500 playlists',
    () async {
      for (final modern in [true, false]) {
        final session = CompanionSession(
          LinkTarget.parse('http://127.0.0.1:26789'),
          client: MockClient((request) async {
            return http.Response(
              jsonEncode({
                'collections': [
                  for (var i = 0; i < 500; i++) {'key': 'pc:$i'},
                ],
                if (modern) 'nextAfter': null,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        addTearDown(session.close);
        final result = await session.collectionSync.collections();
        expect(result['collections'], hasLength(500));
        expect(result['mayBeTruncated'] == true, !modern);
      }
    },
  );

  testWidgets('rejected playback and target', (t) async {
    const play = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, s) {}),
    );
    final remote = RemoteController()
      ..setForeground(false)
      ..open(SampleRemote(), sample: true);
    await t.pump();
    final controller = PlayerController(
      playback: LocalPlayback.device!,
      onLocalPlay: () => remote.setRemoteMode(false),
      outputSelection: () => remote.outputSelection,
    );
    final song = SampleLibrary().deviceTracks.first;
    final link = LocalLinkTrack(
      sourceKey: 'pc',
      trackId: 't',
      title: 'One',
      artist: 'Band',
      duration: const Duration(seconds: 60),
      url: Uri.parse('http://example.invalid/t'),
    );
    final rejected = <String>[];
    bus.setMockMethodCallHandler(play, (call) async {
      rejected.add(call.method);
      throw PlatformException(code: 'trackMissing');
    });
    addTearDown(() {
      controller.dispose();
      remote.dispose();
      bus.setMockMethodCallHandler(play, null);
      bus.setMockStreamHandler(events, null);
    });
    for (final mode in ['local', 'cloud', 'link', 'queue', 'moment']) {
      remote.setRemoteMode(true);
      expect(remote.remoteMode, true);
      final request = () async {
        switch (mode) {
          case 'local':
            controller.play(song);
          case 'cloud':
            controller.playCloudEntries('demo', [
              (song, const CloudEntry(key: 'a', name: 'a', trackId: 'a')),
            ], 0);
          case 'link':
            await controller.playLinkTrack(link, from: Duration.zero);
          case 'queue':
            await controller.playLinkQueue([link]);
          case 'moment':
            await controller.startLocal(
              () => LocalPlayback.device!.playMoment('q', 'm'),
            );
        }
      }();
      final before = remote.remoteMode;
      try {
        await request;
      } on PlatformException catch (_) {}
      await t.pump();
      expect(before, isTrue);
      expect(remote.remoteMode, isTrue, reason: mode);
    }
    expect(rejected.length, 5);
    final gate = Completer<void>();
    final pending = controller.startLocal(() => gate.future);
    remote.setRemoteMode(false);
    remote.setRemoteMode(true);
    gate.complete();
    await pending;
    expect(remote.remoteMode, isTrue);
    await controller.startLocal(() async {});
    expect(remote.remoteMode, isFalse);
  });

  for (final mode in [
    'delete',
    'cancel',
    'early',
    'late',
    'writtenDrift',
    'ok',
  ]) {
    testWidgets('sync $mode', (t) async {
      final deleting = ['delete', 'cancel', 'writtenDrift'].contains(mode);
      const library = MethodChannel('app.echo.platform/library');
      const key = 'pc:12';
      final bus = t.binding.defaultBinaryMessenger;
      final r1 = {
        'key': key,
        'name': 'Audit Set',
        'exists': true,
        'tracks': [],
        'revision': 'p1',
      };
      final r2 = {
        ...r1,
        'revision': 'p2',
        'tracks': [
          {'title': 'Late', 'artist': 'Band', 'durationMs': 60000},
        ],
      };
      final phone = {
        ...r1,
        'revision': 'f1',
        'name': deleting ? '' : 'Audit Set',
        'exists': !deleting,
      };
      final row = {
        'key': key,
        'name': 'Audit Set',
        'trackCount': 0,
        'favorites': false,
      };
      final removed = {...r1, 'exists': false};
      var reads = 0;
      final written = <Map>[];
      final remembered = <Map>[];
      final remote = Active(
        CompanionSession(
          LinkTarget.parse('http://127.0.0.1:26789'),
          client: MockClient((req) async {
            Object data;
            if (req.url.path.endsWith('/collections')) {
              data = req.url.queryParameters['after'] == null
                  ? {'collections': [], 'nextAfter': 'pc:11'}
                  : {
                      'collections': [row],
                    };
              if (req.url.queryParameters.containsKey('after')) {
                expect(req.url.queryParameters['after'], 'pc:11');
              }
            } else if (req.url.path.endsWith('/state')) {
              if (req.url.queryParameters['key'] == 'favorites') {
                data = {...r1, 'key': 'favorites'};
              } else {
                reads++;
                data = deleting
                    ? (written.isEmpty
                          ? r1
                          : {...removed, 'name': '', 'revision': 'p3'})
                    : (mode != 'ok' && reads >= (mode == 'early' ? 2 : 3)
                          ? r2
                          : r1);
              }
            } else if (req.url.path.endsWith('/replace')) {
              written.add((jsonDecode(req.body) as Map)['desired']);
              data = {
                'matched': 0,
                'missing': 0,
                'keptExisting': false,
                if (mode == 'writtenDrift') 'revision': 'p2',
              };
            } else {
              throw StateError(req.url.path);
            }
            return http.Response.bytes(
              utf8.encode(jsonEncode(data)),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
      );
      bus.setMockMethodCallHandler(library, (m) async {
        final op = m.arguments['operation'];
        final payload = jsonDecode(m.arguments['payload']);
        if (op == 'list') {
          return jsonEncode(
            payload['offset'] == 0
                ? {'collections': [], 'nextOffset': 200}
                : {
                    'collections': [if (!deleting) row],
                  },
          );
        }
        if (op == 'snapshot') return jsonEncode(phone);
        if (op == 'plan') {
          return jsonEncode({
            'phone': phone,
            'pc': deleting ? removed : r1,
            'conflict': false,
            'keptExisting': false,
            'phoneChanged': false,
            'pcChanged': deleting,
          });
        }
        if (op == 'remember') {
          remembered.add(payload);
          return '{}';
        }
        throw StateError(op);
      });
      addTearDown(() {
        bus.setMockMethodCallHandler(library, null);
        remote.companion.close();
        remote.dispose();
        t.view.reset();
      });
      t.view.physicalSize = const Size(412, 892);
      t.view.devicePixelRatio = 1;
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: echoTheme(Brightness.light),
          home: ToastHost(
            bottom: 0,
            child: LinkCollectionSyncPage(
              remote: remote,
              session: remote.companion,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Audit Set'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      final visible = t
          .widgetList<Text>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Text),
            ),
          )
          .map((w) => w.data)
          .join(' | ');
      await t.tap(find.text('Apply'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 480));
      await t.pump(const Duration(milliseconds: 600));
      if (deleting) {
        expect(visible, contains('Delete playlist'));
        expect(visible, contains('Audit Set'));
        expect(written, isEmpty);
        expect(find.text('The song files will be kept.'), findsOneWidget);
        await t.tap(
          mode == 'cancel'
              ? find.text('Cancel')
              : find.widgetWithText(FilledButton, 'Delete playlist'),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
        if (mode == 'cancel') {
          expect(written, isEmpty);
        } else {
          expect(written.single['exists'], isFalse);
        }
      }
      if (mode == 'delete' || mode == 'ok') {
        expect(remembered.single['pc']['revision'], deleting ? 'p3' : 'p1');
        expect(remembered.single['expectedPcRevision'], deleting ? 'p3' : 'p1');
        expect(remembered.single['expectedPhoneRevision'], 'f1');
      } else {
        expect(remembered, isEmpty);
        if (mode == 'early') expect(reads, 2);
        if (mode == 'late' || mode == 'writtenDrift') expect(reads, 3);
      }
      await t.pump(const Duration(seconds: 4));
    });
  }
}
