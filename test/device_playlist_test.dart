import 'dart:async';

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/select_mark.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/library/device_playlist_order_page.dart';
import 'package:echo_mobile/features/library/playlist_track_picker.dart';
import 'package:echo_mobile/features/library/playing_playlist.dart';
import 'package:echo_mobile/features/library/playlist_history.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/track_info_sheet.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> _track(String id) => {
  'id': id,
  'title': 'Song $id',
  'artist': 'Artist',
  'durationMs': 1000,
  'clipStartMs': 0,
  'clipEndMs': 0,
};

Map<String, Object?> _page(
  List<String> ids,
  int total, {
  List<int>? members,
  int revision = 10,
}) => {
  'total': total,
  'entries': [
    for (final (index, id) in ids.indexed)
      {
        'id': id,
        'title': 'Song $id',
        'subtitle': 'Artist',
        'count': 0,
        'track': _track(id),
        if (members != null) ...{
          'memberId': members[index],
          'playlistRevision': revision,
        },
      },
  ],
};

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: home,
);

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('app.echo.platform/library');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('picker marks playlists that already hold the songs', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'playlistTargets' => [
          {'id': 'p1', 'title': 'Morning', 'count': 4, 'contains': 2},
          {'id': 'p2', 'title': 'Night', 'count': 9, 'contains': 1},
        ],
        'collectionChange' => {'added': 1, 'present': 1, 'skipped': 0},
        'collection' => {'total': 0, 'entries': <Object?>[]},
        'isFavorite' => false,
        _ => null,
      };
    });
    bool? added;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  added = await chooseDevicePlaylist(context, ['a', 'b']),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(calls.firstWhere((c) => c.method == 'playlistTargets').arguments, {
      'trackIds': ['a', 'b'],
    });
    calls.clear();
    expect(find.text('4 tracks · Already added'), findsOneWidget);
    expect(find.text('9 tracks · 1 already here'), findsOneWidget);
    await tester.tap(find.text('Morning'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Night'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'collectionChange');
    expect(calls.last.arguments, {
      'action': 'addMany',
      'id': 'p2',
      'trackIds': ['a', 'b'],
    });
    expect(added, isTrue);
  });

  testWidgets('picker pins Liked Songs, which favorites the new songs', (
    tester,
  ) async {
    final favorites = {'a'};
    final toggled = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map?;
      return switch (call.method) {
        'playlistTargets' => [
          {'id': 'p1', 'title': 'Morning', 'count': 4, 'contains': 0},
        ],
        'collection' => {'total': 7, 'entries': <Object?>[]},
        'isFavorite' => favorites.contains(args!['trackId']),
        'collectionChange' when args!['action'] == 'toggleFavorite' => () {
          toggled.add(args['trackId'] as String);
          return favorites.add(args['trackId'] as String);
        }(),
        _ => null,
      };
    });
    bool? added;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  added = await chooseDevicePlaylist(context, ['a', 'b']),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    final liked = tester.getTopLeft(find.text('Liked Songs'));
    expect(liked.dy, lessThan(tester.getTopLeft(find.text('Morning')).dy));
    expect(find.text('7 tracks · 1 already here'), findsOneWidget);
    await tester.tap(find.text('Liked Songs'));
    await tester.pumpAndSettle();
    expect(toggled, ['b']);
    expect(added, isTrue);
  });

  test('adding only songs already present reports no change', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'added': 0, 'present': 2, 'skipped': 0},
    );
    final result = await const LocalCollections().addAll('p', ['a', 'b']);
    expect(result, (added: 0, present: 2, skipped: 0));
  });

  testWidgets('reorder page loads remaining pages and moves at once', (
    tester,
  ) async {
    final requested = <int>[];
    final moved = Completer<int>();
    final moves = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'collectionChange') {
        moves.add(call.arguments);
        return moved.future;
      }
      final page = call.arguments['page'] as int;
      requested.add(page);
      final start = (page - 1) * 50;
      final members = [for (var i = start; i < start + 50 && i < 120; i++) i];
      return _page(
        [
          for (final i in members)
            if (i == 2) 't0' else 't$i',
        ],
        120,
        members: members,
      );
    });
    await tester.pumpWidget(
      _app(const DevicePlaylistOrderPage(playlistId: 'p')),
    );
    await tester.pumpAndSettle();
    expect(requested, [1, 2, 3]);
    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    expect(find.text('Song t0'), findsNWidgets(2));
    list.onReorderItem!(2, 0);
    await tester.pump();
    // The drop shows before the write finishes.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('2'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey('0'))).dy),
    );
    expect(moves, [
      {
        'action': 'moveMember',
        'id': 'p',
        'memberId': 2,
        'anchorId': 0,
        'revision': 10,
      },
    ]);
    moved.complete(11);
    await tester.pumpAndSettle();
    expect(requested, [1, 2, 3]);
  });

  testWidgets(
    'a single repeat and selected entries can be removed independently',
    (tester) async {
      const playback = MethodChannel('app.echo.platform/playback');
      const playerEvents = EventChannel('app.echo.platform/playback/state');
      const scanEvents = EventChannel('app.echo.platform/library/progress');
      late MockStreamHandlerEventSink playbackSink;
      for (final events in [playerEvents, scanEvents]) {
        messenger.setMockStreamHandler(
          events,
          MockStreamHandler.inline(
            onListen: (_, sink) {
              if (events == playerEvents) playbackSink = sink;
            },
          ),
        );
      }
      final requests = <MethodCall>[];
      messenger.setMockMethodCallHandler(playback, (call) async {
        requests.add(call);
        return null;
      });
      final members = {1: 'a', 2: 'b', 3: 'a', 4: 'c'};
      var revision = 10;
      final writes = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'collection':
            if (call.arguments['query'] == 'a') {
              return _page(['a', 'a'], 2, members: [3, 1], revision: revision);
            }
            return _page(
              members.values.toList(),
              members.length,
              members: members.keys.toList(),
              revision: revision,
            );
          case 'collectionChange':
            writes.add(call.arguments);
            final ids = call.arguments['memberIds'] as List;
            for (final id in ids) {
              members.remove(id);
            }
            revision++;
            return ids.length;
        }
        return null;
      });
      final player = PlayerController(playback: LocalPlayback.device!);
      addTearDown(() {
        player.dispose();
        messenger.setMockMethodCallHandler(playback, null);
        for (final events in [playerEvents, scanEvents]) {
          messenger.setMockStreamHandler(events, null);
        }
      });
      await tester.pumpWidget(
        _app(
          ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(
              player: player,
              child: Scaffold(
                body: DeviceLibraryPage(
                  library: LocalMusicLibrary.device!,
                  parent: LocalCollectionParent.playlist,
                  entry: LocalCollectionEntry.fromMap(const {
                    'id': 'local:p',
                    'title': 'Mine',
                    'subtitle': '',
                    'count': 4,
                    'editable': true,
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final repeats = tester
          .widgetList<TrackTile>(find.byType(TrackTile))
          .where((row) => row.track.id == 'a');
      expect(repeats, hasLength(2));
      await tester.tap(find.text('Play all'));
      await tester.pumpAndSettle();
      expect(
        requests.where((r) => r.method == 'playlistQueue').single.arguments,
        {'id': 'local:p', 'query': '', 'action': 'play'},
      );
      repeats.last.onTap!();
      await tester.pumpAndSettle();
      final play = requests.singleWhere((r) => r.method == 'play');
      expect(play.arguments['startIndex'], 2);
      expect(play.arguments['continuation']['playlistMembers'], [1, 2, 3, 4]);
      for (final member in [3, 1, 3]) {
        playbackSink.success({
          'trackId': 'a',
          'playlistId': 'local:p',
          'playlistMemberId': member,
          'queueIndex': 2,
          'queueRevision': 7,
          'title': 'Song a',
          'artist': 'Artist',
          'positionMs': 0,
          'durationMs': 1000,
          'playing': false,
          'buffering': false,
          'speed': 1.0,
          'hasNext': true,
          'hasPrevious': true,
          'output': 'system',
          'exclusive': false,
        });
        await tester.pumpAndSettle();
        final rows = tester.widgetList<TrackTile>(find.byType(TrackTile));
        expect(rows.where((row) => row.isCurrent), hasLength(1));
        expect(rows.elementAt(member - 1).isCurrent, isTrue);
      }
      final search = find.byType(TextField).first;
      await tester.enterText(search, 'a');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.textContaining('Current results 2 tracks'), findsOneWidget);
      final sorted = tester.widgetList<TrackTile>(find.byType(TrackTile));
      expect(sorted.map((row) => row.isCurrent), [true, false]);
      await tester.enterText(search, '');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      tester
          .widgetList<TrackTile>(find.byType(TrackTile))
          .where((row) => row.track.id == 'a')
          .last
          .onMore!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Song a'), findsOneWidget);
      expect(
        tester
            .widgetList<TrackTile>(find.byType(TrackTile))
            .where((r) => r.isCurrent),
        isEmpty,
      );
      await tester.tap(find.bySemanticsLabel('More actions').first);
      await tester.pumpAndSettle();
      expect(find.text('3 tracks'), findsNWidgets(2));
      expect(find.text('4 tracks'), findsNothing);
      await tester.tap(find.text('Select songs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Song a'));
      await tester.tap(find.text('Song c'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Remove from playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(writes, [
        {
          'action': 'removeMembers',
          'id': 'local:p',
          'memberIds': [3],
          'revision': 10,
        },
        {
          'action': 'removeMembers',
          'id': 'local:p',
          'memberIds': [1, 4],
          'revision': 11,
        },
      ]);
      expect(find.text('Song a'), findsNothing);
      expect(find.text('Song b'), findsOneWidget);
      expect(find.byType(SelectMark), findsNothing);
    },
  );

  PlayerController devicePlayer() {
    const playback = MethodChannel('app.echo.platform/playback');
    const playerEvents = EventChannel('app.echo.platform/playback/state');
    const scanEvents = EventChannel('app.echo.platform/library/progress');
    for (final events in [playerEvents, scanEvents]) {
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, sink) {}),
      );
    }
    messenger.setMockMethodCallHandler(playback, (call) async => null);
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(playback, null);
      for (final events in [playerEvents, scanEvents]) {
        messenger.setMockStreamHandler(events, null);
      }
    });
    return player;
  }

  testWidgets(
    'folder slides over the library and adds selected songs in one write',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final player = devicePlayer();
      final writes = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'collection':
            if (call.arguments['kind'] == 'folders') {
              return {
                'total': 1,
                'entries': [
                  {
                    'id': 'Music/song',
                    'title': 'song',
                    'subtitle': 'Music/song',
                    'count': 20,
                  },
                ],
              };
            }
            if (call.arguments['parentKind'] == 'folder') {
              return _page(List.generate(20, (i) => i.toString()), 20);
            }
            return _page([], 0);
          case 'playlistTargets':
            return [
              {'id': 'local:p', 'title': 'Night', 'count': 3, 'contains': 0},
            ];
          case 'isFavorite':
            return false;
          case 'collectionChange':
            writes.add(call.arguments);
            return {'added': 2, 'present': 0, 'skipped': 0};
        }
        return null;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: echoTheme(Brightness.light),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          builder: (_, child) => ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(player: player, child: child!),
          ),
          home: Scaffold(
            body: DeviceLibraryPage(
              library: LocalMusicLibrary.device!,
              startTab: LocalCollectionKind.folders,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> checkSlide() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        final detail = find.byType(DeviceLibraryPage).last;
        expect(tester.getTopLeft(detail).dx, inExclusiveRange(0, 360));
        expect(
          tester.renderObject(detail),
          paints..rect(
            rect: Offset.zero & tester.getSize(detail),
            color: EchoColors.light.bg,
          ),
        );
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('song'));
      await checkSlide();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('Remove from playlist'), findsNothing);
      await tester.tap(find.text('Song 0'));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -580));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Song 10'));
      await tester.pump();
      await tester.tap(find.text('Add to playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Night'));
      await tester.pumpAndSettle();
      expect(writes, [
        {
          'action': 'addMany',
          'id': 'local:p',
          'trackIds': ['0', '10'],
        },
      ]);
      expect(find.byType(SelectMark), findsNothing);
      await tester.binding.handlePopRoute();
      await checkSlide();
      expect(find.byType(DeviceLibraryPage), findsOneWidget);
    },
  );

  testWidgets('long-press starts selection and back leaves it first', (
    tester,
  ) async {
    final player = devicePlayer();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'collection') return _page(['a', 'b', 'c'], 3);
      return null;
    });
    await tester.pumpWidget(
      _app(
        ConnectedDevice(
          name: null,
          sample: false,
          child: PlayerScope(
            player: player,
            child: Scaffold(
              body: DeviceLibraryPage(
                library: LocalMusicLibrary.device!,
                parent: LocalCollectionParent.playlist,
                entry: LocalCollectionEntry.fromMap(const {
                  'id': 'local:p',
                  'title': 'Mine',
                  'subtitle': '',
                  'count': 3,
                  'editable': true,
                }),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select'), findsOneWidget);
    await tester.longPress(find.text('Song b'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from playlist'), findsOneWidget);
    expect(find.byType(SelectMark), findsNWidgets(3));
    expect(
      tester
          .widgetList<SelectMark>(find.byType(SelectMark))
          .map((m) => m.selected),
      [false, true, false],
    );

    // 系统返回先退出多选，页面还在。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SelectMark), findsNothing);
    expect(find.text('Song b'), findsOneWidget);
  });

  testWidgets('long-pressing a playlist row deletes it without leaving', (
    tester,
  ) async {
    const playback = MethodChannel('app.echo.platform/playback');
    const playerEvents = EventChannel('app.echo.platform/playback/state');
    const scanEvents = EventChannel('app.echo.platform/library/progress');
    for (final events in [playerEvents, scanEvents]) {
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, sink) {}),
      );
    }
    messenger.setMockMethodCallHandler(playback, (call) async => null);
    var lists = [
      {
        'id': 'local:p',
        'title': 'Mine',
        'subtitle': '',
        'count': 3,
        'editable': true,
      },
    ];
    final writes = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'collection':
          return {'total': lists.length, 'entries': lists};
        case 'collectionChange':
          writes.add(call.arguments);
          lists = [];
          return true;
      }
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(playback, null);
      for (final events in [playerEvents, scanEvents]) {
        messenger.setMockStreamHandler(events, null);
      }
    });
    await tester.pumpWidget(
      _app(
        ConnectedDevice(
          name: null,
          sample: false,
          child: PlayerScope(
            player: player,
            child: Scaffold(
              body: DeviceLibraryPage(
                library: LocalMusicLibrary.device!,
                startTab: LocalCollectionKind.playlists,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Mine'));
    await tester.pumpAndSettle();
    // 列表里只给不依赖歌单页的操作。
    expect(find.text('Add songs'), findsNothing);
    await tester.tap(find.text('Delete playlist'));
    await tester.pumpAndSettle();
    // 确认抽屉的标题是「Delete “Mine”?」，同名文字只剩确认按钮。
    await tester.tap(find.text('Delete playlist'));
    await tester.pumpAndSettle();
    expect(writes, [
      {'action': 'delete', 'id': 'local:p'},
    ]);
    expect(find.byType(DeviceLibraryPage), findsOneWidget);
    expect(find.text('Mine'), findsNothing);
  });

  testWidgets(
    'Select all moves all 2001 occurrences, including offscreen repeats, in one transaction',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final player = devicePlayer();
      final rows = List.generate(2001, (i) => i.isEven ? 'a' : 'b');
      final keys = List.generate(2001, (i) => 5000 + i);
      final writes = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map? ?? {};
        switch (call.method) {
          case 'collection':
            return _page(
              rows.take(50).toList(),
              rows.length,
              members: keys.take(50).toList(),
            );
          case 'playlistSelection':
            return {'revision': 10, 'memberIds': keys, 'trackIds': rows};
          case 'playlistTargets':
            expect(args['exclude'], 'local:p');
            expect(args['trackIds'], rows);
            return [
              {
                'id': 'local:target',
                'title': 'Road',
                'count': 2000,
                'revision': 28,
              },
            ];
          case 'collectionChange':
            writes.add(args);
            return rows.length;
        }
        return null;
      });
      await tester.pumpWidget(
        _app(
          ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(
              player: player,
              child: Scaffold(
                body: DeviceLibraryPage(
                  library: LocalMusicLibrary.device!,
                  parent: LocalCollectionParent.playlist,
                  entry: LocalCollectionEntry.fromMap({
                    'id': 'local:p',
                    'title': 'Mine',
                    'subtitle': '',
                    'count': rows.length,
                    'editable': true,
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('Deselect all'), findsOneWidget);
      await tester.tap(find.text('Move to playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Road'));
      await tester.pumpAndSettle();
      expect(writes.single, {
        'action': 'transfer',
        'id': 'local:p',
        'target': 'local:target',
        'revision': 10,
        'memberIds': keys,
      });
      expect(find.byType(SelectMark), findsNothing);
    },
  );

  testWidgets(
    'history offers a copy for a later revision, direct restore consumes just one event',
    (tester) async {
      final events = [
        {
          'event': 9,
          'title': 'Road',
          'reason': 'delete',
          'time': 1000,
          'count': 4,
          'changed': false,
        },
        {
          'event': 8,
          'title': 'Mix',
          'reason': 'replace',
          'time': 500,
          'count': 2,
          'changed': true,
        },
      ];
      final writes = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'playlistHistory') return events;
        if (call.method == 'collectionChange') {
          writes.add(call.arguments);
          events.removeWhere((row) => row['event'] == call.arguments['event']);
          return 'local:p';
        }
        return null;
      });
      await tester.pumpWidget(_app(const PlaylistHistoryPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore playlist').first);
      await tester.pumpAndSettle();
      expect(writes.single, {'action': 'restorePlaylist', 'event': 9});
      expect(find.text('Road'), findsNothing);
      await tester.tap(find.text('Restore playlist'));
      await tester.pumpAndSettle();
      expect(writes, hasLength(1));
      final field = find.byType(TextField);
      await tester.enterText(field, 'Mix copy');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(writes.last, {
        'action': 'restorePlaylist',
        'event': 8,
        'name': 'Mix copy',
      });
    },
  );

  testWidgets(
    'current iOS song uses its own catalog and checks the old membership before writing',
    (tester) async {
      final player = devicePlayer();
      const ios = MethodChannel('app.echo.platform/ios-audio-files');
      final writes = <Object?>[];
      messenger.setMockMethodCallHandler(ios, (call) async {
        if (call.method == 'catalog') {
          return {
            'tracks': [
              {'id': 'ios-song'},
            ],
            'playlists': [
              {
                'id': 'list',
                'name': 'Morning',
                'trackIds': ['x', 'x'],
              },
            ],
          };
        }
        if (call.method == 'replacePlaylist') {
          writes.add(call.arguments);
          return 'list';
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(ios, null));
      await tester.pumpWidget(
        _app(
          PlayerScope(
            player: player,
            child: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => addPlayingTrack(
                    ctx,
                    'ios-song',
                    ios: const IosAudioFiles(),
                  ),
                  child: const Text('pick'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Morning'));
      await tester.pumpAndSettle();
      expect(writes.single, {
        'id': 'list',
        'trackIds': ['x', 'x', 'ios-song'],
        'expectedIds': ['x', 'x'],
        'expectedName': 'Morning',
      });
    },
  );

  testWidgets(
    'info opened from a dismissed sheet still jumps to a containing playlist',
    (t) async {
      final track = SampleLibrary().local.first;
      final player = devicePlayer();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'trackPlaylists') {
          expect(call.arguments['trackId'], track.id);
          return [
            {
              'id': 'local:mix',
              'title': 'Mix',
              'subtitle': '',
              'count': 1,
              'editable': true,
            },
          ];
        }
        if (call.method == 'collection') return _page(['a'], 1, members: [11]);
        return null;
      });
      await t.pumpWidget(
        MaterialApp(
          theme: echoTheme(Brightness.light),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          builder: (_, child) => ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(player: player, child: child!),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    builder: (settings) => TextButton(
                      onPressed: () {
                        Navigator.pop(settings);
                        showTrackInfo(
                          settings,
                          track,
                          lyrics: const [],
                          playback: LocalPlaybackSnapshot(trackId: track.id),
                        );
                      },
                      child: const Text('info'),
                    ),
                  );
                },
                child: const Text('settings'),
              ),
            ),
          ),
        ),
      );
      for (final label in ['settings', 'info', 'Appears in playlists', 'Mix']) {
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }
      expect(find.byType(DeviceLibraryPage), findsOneWidget);
      expect(find.text('Song a'), findsOneWidget);
    },
  );

  testWidgets(
    'playing Navidrome songs add only to the original server account',
    (t) async {
      const cloud = MethodChannel('app.echo.platform/cloud');
      const events = EventChannel('app.echo.platform/playback/state');
      late MockStreamHandlerEventSink sink;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, s) {
            sink = s;
          },
        ),
      );
      final player = PlayerController(playback: LocalPlayback.device!);
      final writes = <Map>[];
      var user = 'listener';
      messenger.setMockMethodCallHandler(cloud, (call) async {
        switch (call.method) {
          case 'sources':
            return {
              'entries': [
                {
                  'id': 'account',
                  'name': 'Server',
                  'kind': 'navidrome',
                  'user': user,
                },
              ],
            };
          case 'navidromePage':
            expect(call.arguments['id'], 'account');
            return {
              'entries': [
                {'key': 'mine', 'name': 'Road', 'owner': 'listener'},
                {'key': 'other', 'name': 'Private', 'owner': 'someone else'},
              ],
            };
          case 'navidromeChange':
            writes.add(call.arguments as Map);
            return 'mine';
        }
        return null;
      });
      addTearDown(() {
        player.dispose();
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(cloud, null);
      });
      const id = 'cloud:server-song';
      await t.pumpWidget(
        _app(
          PlayerScope(
            player: player,
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => addPlayingTrack(context, id),
                  child: const Text('Add song'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      sink.success({
        'trackId': id,
        'title': 'Cloud song',
        'artist': 'Test',
        'navidromeSong': {'sourceId': 'account', 'key': 'song-key'},
        'positionMs': 0,
        'durationMs': 1000,
        'playing': false,
        'buffering': false,
        'speed': 1.0,
        'hasNext': false,
        'hasPrevious': false,
        'output': 'system',
        'exclusive': false,
      });
      await t.pumpAndSettle();
      for (final changed in [false, true]) {
        await t.tap(find.text('Add song'));
        await t.pumpAndSettle();
        expect(find.text('Private'), findsNothing);
        if (changed) user = 'another-user';
        await t.tap(find.text('Road'));
        await t.pumpAndSettle();
      }
      expect(writes, hasLength(1));
      expect(writes.single['id'], 'account');
      expect(writes.single['song'], 'song-key');
      expect(writes.single['key'], 'mine');
    },
  );

  testWidgets('songs already in the playlist cannot be picked again', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'tracks':
          return {
            'tracks': [_track('a'), _track('b')],
            'totalCount': 2,
          };
        case 'playlistContains':
          expect(call.arguments, {
            'id': 'local:p',
            'trackIds': ['a', 'b'],
          });
          return ['a'];
      }
      return null;
    });
    List<String>? picked;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await Navigator.push(
              context,
              MaterialPageRoute<List<String>>(
                builder: (_) => PlaylistTrackPicker(
                  library: LocalMusicLibrary.device!,
                  playlistId: 'local:p',
                  title: 'Mine',
                ),
              ),
            ),
            child: const Text('Start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    final marks = tester.widgetList<SelectMark>(find.byType(SelectMark));
    expect([for (final m in marks) m.locked], [true, false]);
    await tester.tap(find.text('Song a'));
    await tester.tap(find.text('Song b'));
    await tester.pump();
    await tester.tap(find.text('Add 1 track'));
    await tester.pumpAndSettle();
    expect(picked, ['b']);
  });
}
