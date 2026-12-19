import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/library/library_tabs.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('default order includes genres after artists', () {
    expect(LibraryTabLayout.parse('', '').order, [
      LibraryTab.tracks,
      LibraryTab.playlists,
      LibraryTab.albums,
      LibraryTab.artists,
      LibraryTab.genres,
      LibraryTab.folders,
      LibraryTab.liked,
    ]);
  });

  test(
    'genres are hidden by default, including upgrades from 26.12.4',
    () async {
      final fresh = LibraryTabLayout.of(SettingsController());
      expect(fresh.hidden, {LibraryTab.genres});
      expect(fresh.visible, isNot(contains(LibraryTab.genres)));

      // 26.12.4 存的隐藏项为空：换到新默认，流派隐藏。
      final untouched = await SettingsController.load(
        MemorySettingsStore({'libraryTabsHidden': ''}),
      );
      expect(LibraryTabLayout.of(untouched).hidden, {LibraryTab.genres});
      // 关过别的标签：原样保留，流派仍显示。
      final custom = await SettingsController.load(
        MemorySettingsStore({'libraryTabsHidden': 'liked'}),
      );
      expect(LibraryTabLayout.of(custom).hidden, {LibraryTab.liked});

      // 在设置里打开流派后不再被默认值盖掉。
      final on = SettingsController();
      on.setAll(LibraryTabLayout.of(on).toggled(LibraryTab.genres));
      expect(LibraryTabLayout.of(on).shown(LibraryTab.genres), isTrue);
    },
  );

  test('a saved order keeps its arrangement and slots in new tabs', () {
    // 早先存下的顺序里还没有流派：流派插在艺人后面，不挤到末尾。
    final layout = LibraryTabLayout.parse(
      'folders,bogus,artists,tracks,playlists,albums,liked',
      '',
    );
    expect(layout.order, [
      LibraryTab.folders,
      LibraryTab.artists,
      LibraryTab.genres,
      LibraryTab.tracks,
      LibraryTab.playlists,
      LibraryTab.albums,
      LibraryTab.liked,
    ]);
  });

  test('moving and hiding keep at least one tab visible', () {
    final layout = LibraryTabLayout.parse('', '');
    expect(
      layout.moved(0, 2)[LibraryTabLayout.orderKey],
      'playlists,albums,tracks,artists,genres,folders,liked',
    );
    expect(
      layout.moved(6, 0)[LibraryTabLayout.orderKey],
      'liked,tracks,playlists,albums,artists,genres,folders',
    );

    final one = LibraryTabLayout.parse(
      '',
      'tracks,playlists,albums,artists,genres,liked',
    );
    expect(one.visible, [LibraryTab.folders]);
    expect(one.toggled(LibraryTab.folders), isEmpty);

    final all = LibraryTabLayout.parse('', LibraryTabLayout.defaultOrder);
    expect(all.visible, LibraryTab.values);
  });

  test('a page shows only the tabs it has', () {
    final layout = LibraryTabLayout.parse('', 'tracks');
    expect(layout.visibleWhere((tab) => tab.view != null), [
      LibraryTab.playlists,
      LibraryTab.albums,
      LibraryTab.artists,
      LibraryTab.genres,
      LibraryTab.folders,
    ]);
    // 这一页的标签都关了，就显示它全部的标签。
    final liked = LibraryTabLayout.parse(
      '',
      'tracks,playlists,albums,artists,genres,folders',
    );
    expect(liked.visibleWhere((tab) => tab.view != null), hasLength(6));
  });

  testWidgets('phone library lists genres and opens one', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const library = MethodChannel('app.echo.platform/library');
    const playback = MethodChannel('app.echo.platform/playback');
    const events = [
      EventChannel('app.echo.platform/playback/state'),
      EventChannel('app.echo.platform/library/progress'),
    ];
    for (final channel in events) {
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(onListen: (_, sink) {}),
      );
    }
    messenger.setMockMethodCallHandler(playback, (call) async => null);
    final requests = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(library, (call) async {
      if (call.method != 'collection') return null;
      final args = call.arguments as Map<Object?, Object?>;
      requests.add(args);
      if (args['kind'] == 'genres') {
        return {
          'total': 2,
          'entries': [
            {'id': 'jazz', 'title': 'Jazz', 'subtitle': '', 'count': 6},
            {'id': '', 'title': '', 'subtitle': '', 'count': 2},
          ],
        };
      }
      return {
        'total': 1,
        'entries': [
          {
            'id': 'so-what',
            'title': 'So What',
            'subtitle': 'Miles Davis',
            'count': 0,
            'track': {
              'id': 'so-what',
              'title': 'So What',
              'artist': 'Miles Davis',
              'durationMs': 1000,
              'clipStartMs': 0,
              'clipEndMs': 0,
            },
          },
        ],
      };
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(library, null);
      messenger.setMockMethodCallHandler(playback, null);
      for (final channel in events) {
        messenger.setMockStreamHandler(channel, null);
      }
    });
    // 只留流派和艺人，且流派排在前面：页面落在流派上。
    final settings = SettingsController(
      initial: {
        LibraryTabLayout.orderKey: 'genres,artists',
        LibraryTabLayout.hiddenKey: 'tracks,playlists,albums,folders,liked',
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        builder: (context, child) => SettingsScope(
          settings: settings,
          child: ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(player: player, child: child!),
          ),
        ),
        home: Scaffold(
          body: DeviceLibraryPage(library: LocalMusicLibrary.device!),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('流派'), findsOneWidget);
    expect(find.text('艺人'), findsOneWidget);
    expect(find.text('曲目'), findsNothing);
    expect(find.text('Jazz'), findsOneWidget);
    expect(find.text('未知流派'), findsOneWidget);
    // 一开始就查流派，没有先查被隐藏的曲目。
    expect(requests.map((r) => r['kind']), ['genres']);

    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();
    expect(requests.last['parentKind'], 'genre');
    expect(requests.last['parentId'], 'jazz');
    expect(find.text('So What'), findsOneWidget);
  });

  Future<
    ({
      List<MethodCall> reads,
      List<MethodCall> commands,
      MockStreamHandlerEventSink progress,
    })
  >
  showSongs(WidgetTester tester, {int count = 50}) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const library = MethodChannel('app.echo.platform/library');
    const playback = MethodChannel('app.echo.platform/playback');
    const streams = [
      EventChannel('app.echo.platform/playback/state'),
      EventChannel('app.echo.platform/library/progress'),
    ];
    late MockStreamHandlerEventSink progress;
    for (final stream in streams) {
      messenger.setMockStreamHandler(
        stream,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            if (stream == streams.last) progress = sink;
          },
        ),
      );
    }
    final reads = <MethodCall>[];
    messenger.setMockMethodCallHandler(library, (call) async {
      if (call.method != 'tracks') return null;
      reads.add(call);
      return {
        'totalCount': count + 70,
        'nextOffset': count,
        'tracks': [
          for (var i = 0; i < count; i++)
            {
              'id': 'song-$i',
              'title': 'Song $i',
              'artist': 'Artist',
              'durationMs': 60000,
              'clipStartMs': 0,
              'clipEndMs': 0,
            },
        ],
      };
    });
    final commands = <MethodCall>[];
    messenger.setMockMethodCallHandler(playback, (call) async {
      if (call.method == 'play') commands.add(call);
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final settings = SettingsController();
    addTearDown(() {
      player.dispose();
      settings.dispose();
      messenger.setMockMethodCallHandler(library, null);
      messenger.setMockMethodCallHandler(playback, null);
      for (final stream in streams) {
        messenger.setMockStreamHandler(stream, null);
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => SettingsScope(
          settings: settings,
          child: ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(player: player, child: child!),
          ),
        ),
        home: Scaffold(
          body: DeviceLibraryPage(
            library: LocalMusicLibrary.device!,
            initialKind: LocalCollectionKind.songs,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (reads: reads, commands: commands, progress: progress);
  }

  testWidgets('普通滚动按固定行高定位到曲库深处', (tester) async {
    await showSongs(tester, count: 5000);
    final list = find.ancestor(
      of: find.byType(TrackTile).first,
      matching: find.byType(SliverFixedExtentList),
    );
    expect(
      tester.widget<SliverFixedExtentList>(list).itemExtent,
      TrackTile.extent,
    );
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(TrackTile.extent * 4000);
    await tester.pump();
    expect(find.text('Song 4000'), findsOneWidget);
    final top = tester.getTopLeft(find.text('Song 4000')).dy;
    scroll.jumpTo(scroll.offset + 50);
    await tester.pump();
    expect(
      tester.getTopLeft(find.text('Song 4000')).dy,
      closeTo(top - 50, .01),
    );
  });

  testWidgets('扫描计数只更新状态文字，完成时刷新一次曲目', (tester) async {
    final songs = await showSongs(tester);
    expect(find.byType(TrackTile), findsWidgets);
    var pages = 0, rows = 0;
    final previous = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is DeviceLibraryPage) pages++;
      if (element.widget is TrackTile) rows++;
    };
    Future<void> progress(
      int count, {
      bool automatic = false,
      bool done = false,
    }) async {
      songs.progress.success({
        'id': automatic ? 'auto' : 'manual',
        'phase': done ? 'completed' : 'queryingMediaStore',
        'scannedCount': count,
        'insertedCount': 0,
        'updatedCount': 0,
        'deletedCount': 0,
        'skippedCount': 0,
        'unmatchedCueCount': 0,
        'automatic': automatic,
      });
      await tester.pump();
      await tester.pump();
    }

    for (var i = 1; i <= 10; i++) {
      await progress(i, automatic: true);
    }
    final autoBuilds = (pages, rows);
    await progress(0);
    pages = rows = 0;
    for (var i = 1; i <= 10; i++) {
      await progress(i);
    }
    debugOnRebuildDirtyWidget = previous;
    final l10n = tester.element(find.byType(DeviceLibraryPage)).l10n;
    expect(find.text(l10n.scanningTrackCount(10)), findsOneWidget);
    expect(songs.reads, hasLength(1));
    await progress(10, done: true);
    await progress(10, done: true);
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(2));
    expect(find.text(l10n.scanningTrackCount(10)), findsNothing);
    expect(autoBuilds, (0, 0), reason: '自动扫描不展示进度');
    expect((pages, rows), (0, 0), reason: '手动扫描只更新计数');
  });

  testWidgets('歌曲点播复用已显示的页并把下一页交给播放队列', (tester) async {
    final (:reads, :commands, progress: _) = await showSongs(tester);
    expect(reads, hasLength(1));
    await tester.tap(find.text('Song 1'));
    await tester.pump();
    expect(reads, hasLength(1));
    final arguments = commands.single.arguments as Map;
    expect(arguments['trackId'], 'song-1');
    expect(arguments['startIndex'], 1);
    expect((arguments['trackIds'] as List).last, 'song-49');
    expect(arguments['continuation'], {
      'query': '',
      'browse': (reads.single.arguments as Map)['browse'],
      'cursor': 50,
    });
  });

  testWidgets('PC library follows the tab order and hidden tabs', (
    tester,
  ) async {
    final kinds = <String>[];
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
        final kind = request.url.queryParameters['kind']!;
        kinds.add(kind);
        return http.Response(
          jsonEncode({
            'catalog': {
              'page': 1,
              'pageSize': 50,
              'total': 1,
              'entries': [
                kind == 'genres'
                    ? {'id': 'g', 'title': 'Jazz', 'kind': 'genre', 'count': 3}
                    : {'id': 't', 'title': 'So What', 'kind': 'track'},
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
    final settings = SettingsController(
      initial: {
        LibraryTabLayout.orderKey: 'genres,tracks',
        LibraryTabLayout.hiddenKey: 'playlists,albums,artists,folders,liked',
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: SettingsScope(
          settings: settings,
          child: PcCatalogPage(remote: remote, session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chips = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((chip) => (chip.label as Text).data)
        .toList();
    expect(chips, ['流派', '曲目']);
    // 一开始就查流派，没有先查被隐藏或排在后面的分类。
    expect(kinds, ['genres']);
    expect(find.text('Jazz'), findsOneWidget);

    // 在设置里关掉流派：电脑曲库换到剩下的曲目。
    settings.setAll(LibraryTabLayout.of(settings).toggled(LibraryTab.genres));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsOneWidget);
    expect(kinds, ['genres', 'songs']);
    expect(find.text('So What'), findsOneWidget);
  });
}
