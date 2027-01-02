import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart'
    show localCollectionChanges;
import 'package:echo_mobile/features/library/device_song_scrollbar.dart';
import 'package:echo_mobile/features/library/device_song_window.dart';
import 'package:echo_mobile/features/library/library_refresh.dart';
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
  test('default order includes bands immediately after folders', () {
    expect(LibraryTabLayout.parse('', '').order, [
      LibraryTab.tracks,
      LibraryTab.playlists,
      LibraryTab.albums,
      LibraryTab.artists,
      LibraryTab.genres,
      LibraryTab.folders,
      LibraryTab.bands,
      LibraryTab.liked,
    ]);
    final visible = LibraryTabLayout.of(SettingsController()).visible;
    expect(
      visible.lastIndexOf(LibraryTab.bands),
      visible.indexOf(LibraryTab.folders) + 1,
    );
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
    // 已排过序的旧存档，乐队紧跟文件夹，流派紧跟艺人。
    final layout = LibraryTabLayout.parse(
      'folders,bogus,artists,tracks,playlists,albums,liked',
      '',
    );
    expect(layout.order, [
      LibraryTab.folders,
      LibraryTab.bands,
      LibraryTab.artists,
      LibraryTab.genres,
      LibraryTab.tracks,
      LibraryTab.playlists,
      LibraryTab.albums,
      LibraryTab.liked,
    ]);
  });

  test(
    'explicitly moved bands keep their position even with folders hidden',
    () {
      final layout = LibraryTabLayout.parse(
        'tracks,bands,playlists,albums,artists,genres,folders,liked',
        'folders,genres',
      );
      expect(layout.visible[1], LibraryTab.bands);
      expect(layout.visible, isNot(contains(LibraryTab.folders)));
    },
  );

  test('moving and hiding keep at least one tab visible', () {
    final layout = LibraryTabLayout.parse('', '');
    expect(
      layout.moved(0, 2)[LibraryTabLayout.orderKey],
      'playlists,albums,tracks,artists,genres,folders,bands,liked',
    );
    expect(
      layout.moved(7, 0)[LibraryTabLayout.orderKey],
      'liked,tracks,playlists,albums,artists,genres,folders,bands',
    );

    final one = LibraryTabLayout.parse(
      '',
      'tracks,playlists,albums,artists,bands,genres,liked',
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
      LibraryTab.bands,
    ]);
    // 这一页的标签都关了，就显示它全部的标签。
    final liked = LibraryTabLayout.parse(
      '',
      'tracks,playlists,albums,artists,bands,genres,folders',
    );
    expect(liked.visibleWhere((tab) => tab.view != null), hasLength(7));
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
  showSongs(
    WidgetTester tester, {
    int count = 50,
    int? pagedTotal,
    int Function()? currentTotal,
    int? currentIndex,
    PageMemory? memory,
    Future<int?> Function(MethodCall)? locate,
    Future<void> Function(MethodCall)? beforeRead,
    void Function(int)? cancelled,
    ValueNotifier<bool>? visible,
    bool root = false,
    LocalCollectionKind kind = LocalCollectionKind.songs,
    LocalCollectionParent? parent,
    Object? Function(MethodCall)? catalog,
    Object? Function(MethodCall)? onScan,
    MockStreamHandlerEventSink? active,
    void Function(MockStreamHandlerEventSink)? onPlayback,
  }) async {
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
            if (stream == streams.last) {
              progress = sink;
            } else if (onPlayback != null) {
              onPlayback(sink);
            } else if (pagedTotal != null) {
              sink.success({
                'trackId': 'song-${currentIndex ?? pagedTotal - 1}',
                'positionMs': 0,
                'durationMs': 60000,
                'playing': false,
                'speed': 1.0,
                'hasNext': false,
                'hasPrevious': true,
                'buffering': false,
                'exclusive': false,
                'output': 'system',
              });
            }
          },
        ),
      );
    }
    final reads = <MethodCall>[];
    messenger.setMockMethodCallHandler(library, (call) async {
      if (call.method == 'albums' || call.method == 'collection') {
        reads.add(call);
        return catalog?.call(call);
      }
      if (call.method == 'scanLibrary' || call.method == 'cancelScan') {
        return onScan?.call(call);
      }
      if (call.method == 'trackIndex') return locate?.call(call);
      if (call.method == 'cancelSearchWindow') {
        cancelled?.call(call.arguments['id'] as int);
        return null;
      }
      if (call.method != 'tracks') return null;
      reads.add(call);
      if (beforeRead != null) await beforeRead(call);
      final args = call.arguments as Map;
      final start = args['offset'] as int;
      final limit = args['limit'] as int;
      if (limit > 200) throw PlatformException(code: 'invalidArguments');
      final total = currentTotal?.call() ?? pagedTotal ?? count + 70;
      final end = pagedTotal == null ? count : (start + limit).clamp(0, total);
      return {
        'totalCount': total,
        'nextOffset': end < total ? end : null,
        'tracks': [
          for (var i = start; i < end; i++)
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
        home: PageMemoryScope(
          memory: memory ?? PageMemory(),
          child: Scaffold(
            body: Builder(
              builder: (_) {
                final page = DeviceLibraryPage(
                  library: LocalMusicLibrary.device!,
                  initialKind: root ? null : kind,
                  parent: parent,
                  entry: parent == null
                      ? null
                      : LocalCollectionEntry.fromMap({
                          'id': 'group',
                          'title': parent == LocalCollectionParent.artist
                              ? ''
                              : 'Group',
                          'subtitle': '',
                          'count': 10000,
                          'editable': parent == LocalCollectionParent.playlist,
                        }),
                );
                if (visible == null) return page;
                return ValueListenableBuilder<bool>(
                  valueListenable: visible,
                  builder: (_, active, child) =>
                      TickerMode(enabled: active, child: child!),
                  child: page,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (reads: reads, commands: commands, progress: active ?? progress);
  }

  Map<String, Object?> scan(String id, String phase, {bool auto = false}) => {
    'id': id,
    'phase': phase,
    'scannedCount': 9,
    'insertedCount': 0,
    'updatedCount': 0,
    'deletedCount': 0,
    'skippedCount': 0,
    'unmatchedCueCount': 0,
    'automatic': auto,
  };

  testWidgets('手动下拉可以接管自动扫描，取消只针对打开菜单时的任务', (tester) async {
    final requests = <MethodCall>[];
    final songs = await showSongs(
      tester,
      root: true,
      onScan: (call) {
        requests.add(call);
        return call.method == 'cancelScan' ? true : scan('manual', 'preparing');
      },
    );
    final l = tester.element(find.byType(DeviceLibraryPage)).l10n;
    LibraryRefresh refresh() =>
        tester.widget<LibraryRefresh>(find.byType(LibraryRefresh));
    songs.progress.success(scan('auto', 'queryingMediaStore', auto: true));
    await tester.pump();
    await tester.pump();
    await refresh().onRefresh!();
    await tester.pump();
    expect(requests.single.method, 'scanLibrary');
    songs.progress.success(scan('manual', 'queryingMediaStore'));
    await tester.pump();
    await tester.pump();
    expect(refresh().onRefresh, isNull);
    await tester.tap(find.bySemanticsLabel(l.moreActions).first);
    await tester.pumpAndSettle();
    songs.progress.success(scan('manual', 'completed'));
    await tester.pump();
    songs.progress.success(scan('next', 'queryingMediaStore'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    await tester.tap(find.bySemanticsLabel(l.moreActions).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'cancelScan');
    expect(requests.last.arguments, {'scanId': 'next'});
  });

  testWidgets('加入进行中的扫描立即显示当前进度，最后一个页面退出后清除快照', (tester) async {
    const events = EventChannel('app.echo.platform/library/progress');
    late MockStreamHandlerEventSink sink;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, target) {
          sink = target;
        },
      ),
    );
    final library = LocalMusicLibrary.device!;
    final existing = library.scanProgress.listen((_) {});
    addTearDown(existing.cancel);
    await tester.pump();
    sink.success(scan('ongoing', 'queryingMediaStore'));
    await tester.pump();
    await showSongs(tester, root: true, active: sink);
    final l = tester.element(find.byType(DeviceLibraryPage)).l10n;
    expect(find.text(l.scanningTrackCount(9)), findsOneWidget);
    final refresh = tester.widget<LibraryRefresh>(find.byType(LibraryRefresh));
    expect(refresh.onRefresh, isNull);
    await tester.pumpWidget(const SizedBox());
    expect(library.activeScan?.id, 'ongoing');
    unawaited(existing.cancel());
    expect(library.activeScan, isNull);
  });

  testWidgets('隐藏曲库只记一次刷新，快速回滚不等旧窗口且忽略迟到的读取', (tester) async {
    final memory = PageMemory()
      ..setOffset('local/view/songs/songs/', TrackTile.extent * 1000);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    final stale = Completer<void>();
    final cancelled = <int>[];
    final songs = await showSongs(
      tester,
      pagedTotal: 12000,
      memory: memory,
      visible: visible,
      cancelled: cancelled.add,
      beforeRead: (call) async {
        if (call.arguments['id'] != null && call.arguments['offset'] > 500) {
          await stale.future;
        }
      },
    );
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    visible.value = false;
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      localCollectionChanges.value++;
      await tester.pump(const Duration(milliseconds: 45));
    }
    expect(songs.reads, hasLength(1));
    visible.value = true;
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(2));
    expect(scroll.offset, TrackTile.extent * 1000);
    songs.reads.clear();
    for (final row in [700, 430, 100]) {
      scroll.jumpTo(TrackTile.extent * row);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(2));
    expect(cancelled, [songs.reads.first.arguments['id']]);
    expect(songs.reads.last.arguments['offset'], inInclusiveRange(35, 65));
    expect(find.text('Song 100'), findsOneWidget);
    expect(stale.isCompleted, isFalse);
    stale.complete();
    await tester.pumpAndSettle();
    expect(scroll.offset, TrackTile.extent * 100);
    expect(find.text('Song 100'), findsOneWidget);
    await tester.tap(find.text('Song 100'));
    await tester.pump();
    final args = songs.commands.single.arguments as Map;
    expect(args['trackIds'][args['startIndex']], 'song-100');
    final end = args['continuation']['cursor'] as int;
    expect((args['trackIds'] as List).last, 'song-${end - 1}');
  });

  testWidgets('曲库刷新在途时合并连续变更，隐藏后收到结果仅在恢复时重读一次', (tester) async {
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    final gate = Completer<void>();
    var hold = false;
    final songs = await showSongs(
      tester,
      pagedTotal: 800,
      visible: visible,
      beforeRead: (call) async {
        if (hold) await gate.future;
      },
    );
    hold = true;
    for (var i = 0; i < 4; i++) {
      localCollectionChanges.value++;
      await tester.pump();
    }
    expect(songs.reads, hasLength(2));
    visible.value = false;
    await tester.pump();
    hold = false;
    gate.complete();
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(2));
    visible.value = true;
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(3));
    expect(find.text('Song 0'), findsOneWidget);
  });

  testWidgets('回滚补页失败只有一个重试入口，重试后仍留在目标行', (tester) async {
    final memory = PageMemory()
      ..setOffset('local/view/songs/songs/', TrackTile.extent * 1000);
    var fail = true;
    final songs = await showSongs(
      tester,
      pagedTotal: 12000,
      memory: memory,
      beforeRead: (call) async {
        if (fail && call.arguments['id'] != null) {
          fail = false;
          throw PlatformException(code: 'temporary');
        }
      },
    );
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(TrackTile.extent * 100);
    await tester.pumpAndSettle();
    final retry = find.text(
      tester.element(find.byType(DeviceLibraryPage)).l10n.retry,
    );
    expect(retry, findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(songs.reads, hasLength(3));
    expect(scroll.offset, TrackTile.extent * 100);
    expect(find.text('Song 100'), findsOneWidget);
  });

  testWidgets('旧宿主没有位置查询时，按原生分页上限定位到第 1044 首', (tester) async {
    final songs = await showSongs(tester, pagedTotal: 1044);
    expect(find.text('Song 1043'), findsNothing);
    final l10n = tester.element(find.byType(DeviceLibraryPage)).l10n;
    await tester.tap(find.bySemanticsLabel(l10n.locateNowPlaying));
    await tester.pumpAndSettle();
    expect(songs.reads.map((call) => (call.arguments as Map)['offset']), [
      0,
      50,
      250,
      450,
      650,
      850,
    ]);
    expect(find.text(l10n.libraryActionFailed), findsNothing);
    expect(find.text('Song 1043').hitTestable(), findsOneWidget);
  });

  testWidgets('列表触底自动读下一页，等待时点末行仍交给播放服务续页', (tester) async {
    final pending = Completer<void>();
    final songs = await showSongs(
      tester,
      pagedTotal: 54,
      beforeRead: (call) async {
        if (call.arguments['offset'] == 50) await pending.future;
      },
    );
    expect(songs.reads, hasLength(1));
    final controller = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(songs.reads.map((r) => r.arguments['offset']), [0, 50]);
    await tester.ensureVisible(find.text('Song 49'));
    await tester.tap(find.text('Song 49').hitTestable());
    await tester.pump();
    final args = songs.commands.single.arguments as Map;
    expect(args['startIndex'], 49);
    expect(args['continuation']['cursor'], 50);
    pending.complete();
    await tester.pumpAndSettle();
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Song 53'), findsOneWidget);
    expect(songs.commands, hasLength(1));
    expect(songs.reads, hasLength(2));
  });

  Map<String, Object> catalogPage(MethodCall call, {int revision = 55}) {
    final args = call.arguments as Map;
    final albums = call.method == 'albums';
    if (args['kind'] == 'liked') return {'total': 0, 'entries': []};
    final start = albums
        ? args['offset'] as int
        : ((args['page'] as int) - 1) * 50;
    final limit = albums ? args['limit'] as int : 50;
    final detail = args['parentKind'] != null;
    final total = detail ? 10000 : 120000;
    Map<String, Object> song(int i) => {
      'id': 'song-${i ~/ 2}',
      'title': 'Song $i',
      'artist': 'Artist',
      'durationMs': 60000,
      'clipStartMs': 0,
      'clipEndMs': 0,
    };
    return {
      if (albums) 'totalCount': total else 'total': total,
      if (albums && start + limit < total) 'nextOffset': start + limit,
      (albums ? 'albums' : 'entries'): [
        for (int i = start; i < start + limit && i < total; i++)
          {
            'id': 'item-$i',
            'title': 'Item $i',
            'subtitle': '',
            'count': 2,
            if (albums) ...{
              'lead': song(i),
              'albumArtist': 'Artist',
              'trackCount': 2,
              'durationMs': 120000,
            },
            if (detail) 'track': song(i),
            if (args['parentKind'] == 'playlist') ...{
              'memberId': i + 7,
              'playlistRevision': revision,
            },
          },
      ],
    };
  }

  for (final kind in [
    LocalCollectionKind.albums,
    LocalCollectionKind.artists,
    LocalCollectionKind.playlists,
  ]) {
    testWidgets('大型分类 $kind 快拖至末页，回滚只读目标页', (tester) async {
      final result = await showSongs(tester, kind: kind, catalog: catalogPage);
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView).first)
          .controller!;
      final rect = tester.getRect(find.byType(DeviceSongScrollbar));
      await tester.dragFrom(
        rect.topCenter + const Offset(0, 24),
        Offset(0, rect.height),
      );
      await tester.pumpAndSettle();
      expect(find.text('Item 119999'), findsOneWidget);
      for (var n = 1; n <= 8; n++) {
        scroll.jumpTo(scroll.position.maxScrollExtent * n / 10);
        await tester.pumpAndSettle();
      }
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('Item 0'), findsOneWidget);
      expect(result.reads.length, lessThan(30));
    });
  }

  for (final parent in [
    LocalCollectionParent.playlist,
    LocalCollectionParent.artist,
  ]) {
    testWidgets('大型 $parent 详情按绝对页号续播并保留重复成员', (tester) async {
      final result = await showSongs(
        tester,
        parent: parent,
        catalog: catalogPage,
      );
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView).first)
          .controller!;
      scroll.jumpTo(TrackTile.extent * 8030);
      await tester.pumpAndSettle();
      expect(result.reads.length, lessThan(5));
      await tester.tap(find.text('Song 8031').hitTestable());
      await tester.pump();
      final args = result.commands.single.arguments as Map;
      final next = args['continuation'] as Map;
      expect(next['cursor'], 162);
      expect(args['trackIds'][args['startIndex']], 'song-4015');
      if (parent == LocalCollectionParent.playlist) {
        expect(next['playlistMembers'][args['startIndex']], 8038);
        expect(next['playlistRevision'], 55);
      }
    });
  }

  testWidgets('大歌单翻页时版本变化，重读首页后用新版本续播', (tester) async {
    var revision = 55;
    final result = await showSongs(
      tester,
      parent: LocalCollectionParent.playlist,
      catalog: (call) => catalogPage(call, revision: revision),
    );
    revision++;
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!;
    scroll.jumpTo(TrackTile.extent * 8030);
    await tester.pumpAndSettle();
    expect(
      result.reads.where(
        (call) =>
            call.arguments['page'] == 1 &&
            call.arguments['parentKind'] == 'playlist',
      ),
      hasLength(2),
    );
    await tester.tap(find.text('Song 8031').hitTestable());
    await tester.pump();
    final next = result.commands.single.arguments['continuation'] as Map;
    expect(next['playlistRevision'], revision);
    expect(next['cursor'], 162);
  });

  test('百万首曲库跨段浏览只保留六段，淘汰旧索引，续播不跨空窗', () {
    final window = DeviceSongWindow();
    for (var page = 0; page < 20; page++) {
      final start = page * 50000;
      window.put(
        start,
        LocalTrackPage(
          totalCount: 1000000,
          tracks: List.generate(
            200,
            (i) => LocalMusicTrack(
              id: 'song-${start + i}',
              title: 'Song ${start + i}',
              artist: 'Artist',
              duration: const Duration(minutes: 3),
            ),
          ),
        ),
      );
    }
    expect(window[650000], isNull);
    expect(window[700000]?.id, 'song-700000');
    expect(window.windowStart(950200), 950200);
    expect(window.queueAt(950199).cursor, 950200);
    expect(window.queueAt(950199).tracks.last.id, 'song-950199');
  });

  testWidgets('百万首首屏直达深处，补页沿用本次总数，点播从原位置续接', (tester) async {
    final songs = await showSongs(tester, pagedTotal: 1000000);
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    expect(
      scroll.position.maxScrollExtent,
      greaterThan(999970 * TrackTile.extent),
    );
    expect(songs.reads.single.arguments['knownCount'], isNull);
    scroll.jumpTo(888888 * TrackTile.extent);
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(2));
    final read = songs.reads.last.arguments as Map;
    expect(read['knownCount'], 1000000);
    expect(read['offset'], inInclusiveRange(888820, 888840));
    expect(read['limit'], 200);
    expect(find.byType(TrackTile).evaluate().length, lessThan(30));
    await tester.tap(find.text('Song 888888').hitTestable());
    await tester.pump();
    final args = songs.commands.single.arguments as Map;
    expect(args['trackIds'][args['startIndex']], 'song-888888');
    expect(args['continuation']['cursor'], read['offset'] + 200);
    localCollectionChanges.value++;
    await tester.pumpAndSettle();
    expect(songs.reads.last.arguments['knownCount'], isNull);
  });

  testWidgets('快滚期间曲库缩小，丢弃旧总数直接补读新末页', (tester) async {
    var total = 1000000;
    final songs = await showSongs(
      tester,
      pagedTotal: total,
      currentTotal: () => total,
    );
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    total = 430;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(3));
    expect(songs.reads.last.arguments['knownCount'], isNull);
    expect(songs.reads.last.arguments['offset'], 230);
    expect(find.text('Song 429').hitTestable(), findsOneWidget);
  });

  testWidgets('快速拖动只读落点，末首点播没有续页', (tester) async {
    final songs = await showSongs(tester, pagedTotal: 1000000, root: true);
    final bar = find.byType(DeviceSongScrollbar);
    final rect = tester.getRect(bar);
    final drag = await tester.startGesture(
      rect.topCenter + const Offset(0, 22),
    );
    await drag.moveBy(const Offset(0, 40));
    await tester.pump();
    await drag.moveBy(const Offset(0, 150));
    await tester.pump();
    await drag.moveBy(Offset(0, rect.height));
    await tester.pump();
    expect(find.text('1000000 / 1000000'), findsOneWidget);
    expect(songs.reads, hasLength(1));
    await drag.up();
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(2));
    expect(songs.reads.last.arguments['offset'], greaterThan(999900));
    await tester.tap(find.text('Song 999999').hitTestable());
    await tester.pump();
    final args = songs.commands.single.arguments as Map;
    expect(args['trackIds'][args['startIndex']], 'song-999999');
    expect(args['continuation'], isNull);
  });

  testWidgets('深处恢复、定位、回滚只读附近窗口，点播游标使用绝对偏移', (tester) async {
    final memory = PageMemory()
      ..setOffset('local/view/songs/songs/', TrackTile.extent * 1000);
    final positions = <MethodCall>[];
    final songs = await showSongs(
      tester,
      pagedTotal: 12000,
      memory: memory,
      currentIndex: 8050,
      locate: (call) async {
        positions.add(call);
        return 8050;
      },
    );
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    expect(scroll.offset, TrackTile.extent * 1000);
    expect(songs.reads.single.arguments['offset'], 950);
    expect(find.text('Song 1000'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pumpAndSettle();
    expect(positions.single.arguments['trackId'], 'song-8050');
    expect(
      positions.single.arguments['browse'],
      songs.reads.first.arguments['browse'],
    );
    expect(songs.reads, hasLength(2));
    expect(songs.reads.last.arguments['offset'], 8000);
    expect(songs.reads.last.arguments['limit'], 200);
    expect(find.text('Song 8050').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Song 8050'));
    await tester.pump();
    final args = songs.commands.single.arguments as Map;
    expect(args['startIndex'], 50);
    expect((args['trackIds'] as List).first, 'song-8000');
    expect((args['trackIds'] as List).last, 'song-8199');
    expect(args['continuation']['cursor'], 8200);
    for (final index in [4000, 0]) {
      scroll.jumpTo(TrackTile.extent * index);
      await tester.pumpAndSettle();
      expect(find.text('Song $index'), findsOneWidget);
    }
    expect(songs.reads, hasLength(4));
    // 越过缓存容量后，原来的窗口仍能按绝对位置重新加载。
    for (final index in [500, 1500, 2500, 3500, 4500, 5500, 8050]) {
      scroll.jumpTo(TrackTile.extent * index);
      await tester.pumpAndSettle();
      expect(find.text('Song $index'), findsOneWidget);
    }
    expect(songs.reads, hasLength(11));
    expect(songs.reads.last.arguments['offset'], inInclusiveRange(7950, 8049));
  });

  testWidgets('旧宿主在深处恢复后也可定位到尚未加载的前页', (tester) async {
    final memory = PageMemory()
      ..setOffset('local/view/songs/songs/', TrackTile.extent * 1000);
    final songs = await showSongs(
      tester,
      pagedTotal: 12000,
      memory: memory,
      currentIndex: 10,
    );
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pumpAndSettle();
    expect(songs.reads.map((r) => r.arguments['offset']), [950, 0]);
    expect(find.text('Song 10').hitTestable(), findsOneWidget);
  });

  testWidgets('曲目被筛掉时不再追页，也不改变当前位置', (tester) async {
    final songs = await showSongs(
      tester,
      pagedTotal: 12000,
      locate: (_) async => -1,
    );
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(1));
    expect(find.text('Song 0'), findsOneWidget);
  });

  testWidgets('恢复前曲库已缩小时只补读末页', (tester) async {
    final memory = PageMemory()
      ..setOffset('local/view/songs/songs/', TrackTile.extent * 8000);
    final songs = await showSongs(tester, pagedTotal: 340, memory: memory);
    expect(songs.reads.map((r) => r.arguments['offset']), [7950, 140]);
    expect(find.text('Song 339'), findsOneWidget);
  });

  testWidgets('定位过程中切歌会丢弃旧排名', (tester) async {
    final rank = Completer<int?>();
    late MockStreamHandlerEventSink changes;
    final songs = await showSongs(
      tester,
      pagedTotal: 12000,
      onPlayback: (sink) => changes = sink,
      locate: (_) => rank.future,
    );
    void change(int index) => changes.success({
      'trackId': 'song-$index',
      'positionMs': 0,
      'durationMs': 60000,
      'playing': false,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': true,
      'buffering': false,
      'exclusive': false,
      'output': 'system',
    });
    change(1000);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pump();
    change(1);
    await tester.pump();
    rank.complete(1000);
    await tester.pumpAndSettle();
    expect(songs.reads, hasLength(1));
    expect(find.text('Song 1'), findsOneWidget);
  });

  testWidgets('睡眠定时不刷新曲库，切换播放状态只刷新当前行', (tester) async {
    late MockStreamHandlerEventSink changes;
    await showSongs(tester, onPlayback: (sink) => changes = sink);
    Future<void> update(int song, bool playing, int timer) async {
      changes.success({
        'trackId': 'song-$song',
        'positionMs': 0,
        'durationMs': 60000,
        'playing': playing,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': true,
        'buffering': false,
        'exclusive': false,
        'output': 'system',
        'sleepTimerMinutes': timer,
      });
      await tester.pump();
      await tester.pump();
    }

    await update(1, true, 0);
    final previous = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    var pages = 0;
    final rows = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is DeviceLibraryPage) pages++;
      if (element.widget case TrackTile tile) rows.add(tile.track.id);
    };
    await update(1, true, 15);
    expect(rows, isEmpty);
    await update(1, false, 15);
    expect(rows, ['song-1']);
    rows.clear();
    await update(3, true, 15);
    expect(rows, unorderedEquals(['song-1', 'song-3']));
    expect(pages, 0);
    expect(
      tester
          .widgetList<TrackTile>(find.byType(TrackTile))
          .singleWhere((tile) => tile.isCurrent)
          .track
          .id,
      'song-3',
    );
    await tester.pumpWidget(const SizedBox());
  });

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

    await progress(0, automatic: true);
    pages = rows = 0;
    for (var i = 1; i <= 10; i++) {
      await progress(i, automatic: true);
    }
    final autoBuilds = (pages, rows);
    final autoLabel = tester
        .element(find.byType(DeviceLibraryPage))
        .l10n
        .scanningTrackCount(10);
    expect(find.text(autoLabel), findsOneWidget);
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
    expect(autoBuilds, (0, 0), reason: '自动扫描只更新页头计数');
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
