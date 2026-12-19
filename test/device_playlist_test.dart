import 'dart:async';

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/select_mark.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/library/device_playlist_order_page.dart';
import 'package:echo_mobile/features/library/playlist_track_picker.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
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
      for (final events in [playerEvents, scanEvents]) {
        messenger.setMockStreamHandler(
          events,
          MockStreamHandler.inline(onListen: (_, sink) {}),
        );
      }
      messenger.setMockMethodCallHandler(playback, (call) async => null);
      final members = {1: 'a', 2: 'b', 3: 'a', 4: 'c'};
      var revision = 10;
      final writes = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'collection':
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
      final repeats = tester
          .widgetList<TrackTile>(find.byType(TrackTile))
          .where((row) => row.track.id == 'a');
      expect(repeats, hasLength(2));
      repeats.last.onMore!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Song a'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('More actions').first);
      await tester.pumpAndSettle();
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
