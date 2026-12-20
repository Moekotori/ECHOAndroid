import 'dart:async';

import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/library/library_tag_batch.dart';
import 'package:echo_mobile/features/library/smart_playlist_page.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('app.echo.platform/library');
  testWidgets('an initially unmatched M3U can be corrected before import', (
    tester,
  ) async {
    var corrected = false;
    final calls = <MethodCall>[];
    const candidate = {
      'id': 'local:2',
      'title': 'Alternate',
      'artist': 'Artist',
      'path': 'Music/Alternate.flac',
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'pickM3u':
          return {'session': 7, 'name': 'Old list', 'matched': 0, 'total': 1};
        case 'reviewM3u':
          return [
            {
              'index': 0,
              'name': 'old.flac',
              'state': corrected ? 'Manual' : 'Ambiguous',
              'selected': corrected ? candidate : null,
              'choices': [candidate],
            },
          ];
        case 'correctM3u':
          expect(call.arguments, {
            'session': 7,
            'index': 0,
            'candidate': 'local:2',
          });
          corrected = true;
          return 1;
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => importM3uPlaylist(context),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.text('1. old.flac'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alternate'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'importM3u').single.arguments, {
      'session': 7,
    });
  });

  testWidgets(
    'replacing from M3U confirms the selected playlist and preserves its identity',
    (tester) async {
      final writes = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'importM3u') {
          writes.add(call);
          return null;
        }
        return switch (call.method) {
          'pickM3u' => {
            'session': 8,
            'name': 'Imported',
            'matched': 2,
            'total': 3,
            'duplicates': 1,
            'targets': [
              {
                'id': 'local:destination',
                'name': 'Destination',
                'count': 4,
                'revision': 41,
              },
            ],
          },
          'reviewM3u' => [],
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => importM3uPlaylist(context),
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(find.text('1 unmatched or skipped · 1 repeats'), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace playlist tracks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Destination'));
      await tester.pumpAndSettle();
      expect(find.text('4 tracks before · 2 after'), findsOneWidget);
      expect(writes, isEmpty);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Replace playlist tracks'),
      );
      await tester.pumpAndSettle();
      expect(writes.single.arguments, {
        'session': 8,
        'mode': 'replace',
        'target': 'local:destination',
        'revision': 41,
      });
    },
  );

  test(
    'M3U export forwards the full native browse order for the open playlist',
    () async {
      late MethodCall exported;
      messenger.setMockMethodCallHandler(channel, (call) async {
        exported = call;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await const LocalLibraryFiles().exportPlaylist(
        'local:7',
        'List.m3u8',
        inPage: true,
        query: 'Live',
        browse: {'sort': 'TitleDescending', 'favorites': true},
      );
      expect(exported.method, 'exportM3u');
      expect(exported.arguments, {
        'id': 'local:7',
        'name': 'List.m3u8',
        'inPage': true,
        'query': 'Live',
        'browse': {'sort': 'TitleDescending', 'favorites': true},
      });
    },
  );

  testWidgets('smart playlist retains offscreen rules when saved', (
    tester,
  ) async {
    late MethodCall request;
    messenger.setMockMethodCallHandler(channel, (c) async {
      request = c;
      return 'local:rule:1';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: SmartPlaylistPage()));
    await tester.enterText(find.byType(TextFormField).first, 'Piano');
    await tester.enterText(find.byType(TextFormField).at(1), 'Evans');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(request.method, 'saveSmartPlaylist');
    expect(request.arguments['name'], 'Piano');
    expect(request.arguments['artist'], 'Evans');
  });

  testWidgets(
    'bulk editing previews a replacement and explicit clear, then retries only failures',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tracks = SampleLibrary().local.take(2).toList();
      final writes = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'readTrackTags') {
          return {
            'title': 'Existing song',
            'artist': 'Existing artist',
            'album': 'Existing album',
            'canEdit': true,
          };
        }
        expect(call.method, 'saveTrackTags');
        expect(call.arguments['patch'], {'artist': 'New artist', 'album': ''});
        final id = call.arguments['trackId'] as String;
        writes.add(id);
        if (writes.length == 2) {
          throw PlatformException(code: 'permissionDenied');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: LibraryTagBatch(
            library: LocalMusicLibrary.device!,
            tracks: tracks,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'New artist');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tag-operation-album')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear').last);
      await tester.pumpAndSettle();
      expect(find.byType(FilledButton).hitTestable(), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(writes, isEmpty);
      expect(find.textContaining('Existing album'), findsWidgets);
      await tester.tap(find.byType(FilledButton).hitTestable());
      await tester.pumpAndSettle();
      expect(writes, [tracks.first.id, tracks.last.id]);
      expect(find.byType(FilledButton).hitTestable(), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(writes, [tracks.first.id, tracks.last.id, tracks.last.id]);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsNothing);
      final done = find.widgetWithText(FilledButton, 'Done');
      expect(done, findsOneWidget);
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(find.byType(LibraryTagBatch), findsOneWidget);
      expect(writes, hasLength(3));
    },
  );

  testWidgets(
    'a library refresh during a tap keeps the filtered queue and cursor',
    (tester) async {
      const playback = MethodChannel('app.echo.platform/playback');
      const playerEvents = EventChannel('app.echo.platform/playback/state');
      const scanEvents = EventChannel('app.echo.platform/library/progress');
      final requests = <MethodCall>[];
      final refresh = Completer<void>();
      var filteredReads = 0;
      for (final events in [playerEvents, scanEvents]) {
        messenger.setMockStreamHandler(
          events,
          MockStreamHandler.inline(onListen: (_, sink) {}),
        );
      }
      messenger.setMockMethodCallHandler(playback, (call) async {
        requests.add(call);
        return null;
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'tracks') return null;
        final count = call.arguments['limit'] as int;
        final replacing =
            call.arguments['query'] == 'Live' && ++filteredReads > 1;
        if (replacing) await refresh.future;
        return {
          'tracks': [
            for (var i = 0; i < count; i++)
              {
                'id': replacing ? 'new-$i' : 'song-$i',
                'title': 'Live $i',
                'artist': 'Band',
                'durationMs': 10000,
                'clipStartMs': 0,
                'clipEndMs': 0,
              },
          ],
          'totalCount': 251,
          'nextOffset': count,
        };
      });
      final player = PlayerController(playback: LocalPlayback.device!);
      addTearDown(() {
        player.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(playback, null);
        for (final events in [playerEvents, scanEvents]) {
          messenger.setMockStreamHandler(events, null);
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(
              player: player,
              child: Scaffold(
                body: DeviceLibraryPage(library: LocalMusicLibrary.device!),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Live');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.ensureVisible(find.text('Live 0'));
      localCollectionChanges.value++;
      await tester.pump();
      expect(filteredReads, 2);
      await tester.tap(find.text('Live 0'));
      await tester.pump();
      final play = requests.singleWhere((c) => c.method == 'play');
      expect(play.arguments['trackIds'], List.generate(50, (i) => 'song-$i'));
      expect(play.arguments['continuation']['query'], 'Live');
      expect(play.arguments['continuation']['cursor'], 50);
      expect(play.arguments['continuation']['browse']['sort'], 'Title');
      refresh.complete();
      await tester.pumpAndSettle();
      expect(filteredReads, 2, reason: '点播直接复用正在显示的结果');
      expect(requests.where((c) => c.method == 'play'), hasLength(1));
      await tester.tap(find.text('Live 0'));
      await tester.pump();
      expect(requests.last.arguments['trackId'], 'new-0');
    },
  );

  test(
    'local playback preserves the library cursor and repeated queue entries',
    () async {
      const playback = MethodChannel('app.echo.platform/playback');
      late MethodCall sent;
      messenger.setMockMethodCallHandler(playback, (c) async {
        sent = c;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(playback, null));
      const source = {
        'kind': 'songs',
        'query': 'live',
        'parentKind': 'album',
        'parentId': 'a',
        'cursor': 5,
      };
      await LocalPlayback.device!.play(
        'b',
        trackIds: ['a', 'b', 'a'],
        from: Duration.zero,
        continuation: source,
      );
      expect(sent.arguments['trackIds'], ['a', 'b', 'a']);
      expect(sent.arguments['continuation'], source);
    },
  );
}
