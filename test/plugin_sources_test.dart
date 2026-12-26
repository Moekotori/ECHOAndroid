import 'dart:async';

import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/unified_search_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_sources_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'unified search sends terms only to the chosen authorized plugin',
    (tester) async {
      const library = MethodChannel('app.echo.platform/library');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        library,
        (call) async => switch (call.method) {
          'searchTrackWindow' => {'tracks': [], 'totalCount': 0},
          'searchAlbumWindow' => {'albums': [], 'totalCount': 0},
          'collection' => {'entries': [], 'total': 0},
          _ => [],
        },
      );
      final runtime = _SourceRuntime();
      final player = PlayerController();
      final controller = PluginController(player: player, runtime: runtime);
      await controller.start();
      addTearDown(() async {
        messenger.setMockMethodCallHandler(library, null);
        controller.dispose();
        player.dispose();
        await runtime.updates.close();
      });
      await tester.pumpWidget(
        PluginScope(
          controller: controller,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ConnectedDevice(
              name: null,
              sample: false,
              child: UnifiedSearchPage(library: LocalMusicLibrary.device!),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'query');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(runtime.requests, isEmpty);

      await tester.tap(find.byTooltip('Sources'));
      await tester.pumpAndSettle();
      expect(find.text('Unapproved source'), findsNothing);
      await tester.tap(find.text('Ready source'));
      await tester.pumpAndSettle();
      expect(runtime.requests, [('ready', 'query', 1)]);
      expect(find.text('Found track'), findsOneWidget);

      await tester.tap(find.text('Found track'));
      await tester.pumpAndSettle();
      expect(runtime.played, [('ready', 'the-track')]);
      runtime.updates.add(runtime.snapshot(network: false));
      await tester.pumpAndSettle();
      expect(find.text('Found track'), findsNothing);
    },
  );

  testWidgets('source requests use the selected provider and explicit query', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final runtime = _SourceRuntime();
    final player = PlayerController();
    final controller = PluginController(player: player, runtime: runtime);
    await controller.start();
    addTearDown(() async {
      controller.dispose();
      player.dispose();
      await runtime.updates.close();
    });
    await tester.pumpWidget(
      PluginScope(
        controller: controller,
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PluginSourcesPage(),
        ),
      ),
    );
    expect(find.text('Ready source'), findsOneWidget);
    expect(find.text('Unapproved source'), findsNothing);
    expect(runtime.requests, isEmpty);
    expect(runtime.browsed, isEmpty);

    await tester.tap(find.text('Ready source'));
    await tester.pumpAndSettle();
    expect(runtime.browsed, [('ready', null, 1)]);
    expect(find.text('Provider album'), findsOneWidget);
    await tester.tap(find.text('Provider album'));
    await tester.pumpAndSettle();
    expect(runtime.browsed.last, ('ready', 'album', 1));
    expect(find.text('Found track'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Play this page'));
    await tester.pumpAndSettle();
    final replaced = runtime.queued.single;
    expect(replaced.$1, 'ready');
    expect(replaced.$2, ['the-track', 'second-track']);
    expect(replaced.$3, PluginSourceQueueMode.replace);
    await tester.tap(find.byTooltip('More actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    expect(runtime.queued.last.$2, ['the-track']);
    expect(runtime.queued.last.$3, PluginSourceQueueMode.next);
    await tester.tap(find.text('Queue this page'));
    await tester.pumpAndSettle();
    expect(runtime.queued.last.$2, ['the-track', 'second-track']);
    expect(runtime.queued.last.$3, PluginSourceQueueMode.append);
    expect(runtime.played, isEmpty);
    // 插件页用自己的顶栏，返回键是页首的第一个左箭头。
    await tester.tap(find.byIcon(Icons.chevron_left_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(runtime.browsed.last, ('ready', null, 2));

    await tester.enterText(find.byType(TextField), 'query');
    expect(runtime.requests, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(runtime.requests.last, ('ready', 'query', 1));
    await tester.enterText(find.byType(TextField), ' no matches ');
    await tester.pump();
    expect(runtime.requests, [('ready', 'query', 1)]);
    expect(find.text('Found track'), findsNothing);
    expect(find.text('Play this page'), findsNothing);
    expect(find.text('Queue this page'), findsNothing);
    await tester.tap(find.text('Search Ready source'));
    await tester.pumpAndSettle();
    expect(runtime.requests, [
      ('ready', 'query', 1),
      ('ready', 'no matches', 1),
    ]);
    expect(find.textContaining('no matches'), findsWidgets);
    await tester.tap(find.text('Clear search'));
    await tester.pumpAndSettle();
    expect(runtime.browsed.last, ('ready', null, 1));
    expect(find.text('Provider album'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'query');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Found track'));
    await tester.pumpAndSettle();
    expect(runtime.played, [('ready', 'the-track')]);

    runtime.updates.add(runtime.snapshot(network: false));
    await tester.pumpAndSettle();
    expect(find.text('Found track'), findsNothing);
    expect(
      find.text('Plugin disabled, removed, or awaiting permission'),
      findsOneWidget,
    );
  });

  test('deferred cover becomes available on the same queue item', () async {
    final playback = _Playback();
    final player = PlayerController(playback: playback);
    const id = 'plugin-source:queued';
    playback.updates.add(const LocalPlaybackSnapshot(trackId: id));
    expect(player.track?.id, id);
    expect(player.track?.cover.loadBytes, isNull);
    playback.updates.add(
      const LocalPlaybackSnapshot(
        trackId: id,
        sourceMetadataReady: true,
        hasArtwork: true,
      ),
    );
    expect(player.track?.id, id);
    expect(player.track?.cover.loadBytes, isNotNull);
    player.dispose();
    await playback.updates.close();
  });
}

class _Playback extends Fake implements LocalPlayback {
  final updates = StreamController<LocalPlaybackSnapshot>(sync: true);

  @override
  Stream<LocalPlaybackSnapshot> get state => updates.stream;
}

class _SourceRuntime extends Fake implements PluginRuntime {
  final updates = StreamController<Map<String, Object?>>();
  final requests = <(String, String, int)>[];
  final browsed = <(String, String?, int)>[];
  final played = <(String, String)>[];
  final queued = <(String, List<String>, PluginSourceQueueMode)>[];

  Map<String, Object?> snapshot({required bool network}) => {
    'loaded': true,
    'plugins': [
      _plugin('ready', 'Ready source', network),
      _plugin('unapproved', 'Unapproved source', false),
    ],
  };

  Map<String, Object?> _plugin(String id, String title, bool network) => {
    'id': id,
    'name': title,
    'version': '1',
    'summary': '',
    'enabled': true,
    'requested': ['source.provider', 'network'],
    'grants': ['source.provider', if (network) 'network'],
    'logs': <String>[],
  };

  @override
  Stream<Map<String, Object?>> get snapshots => updates.stream;

  @override
  Future<Map<String, Object?>> start() async => snapshot(network: true);

  @override
  Future<void> setPreferences(String id, Map<String, Object> values) async {}

  @override
  void onTransport(void Function(String, int?)? listener) {}

  @override
  Future<PluginSourcePage> searchSource(
    String id,
    String query,
    int page,
  ) async {
    requests.add((id, query, page));
    if (query == 'no matches') {
      return PluginSourcePage(tracks: const [], hasMore: false);
    }
    return PluginSourcePage(tracks: [_track], hasMore: false);
  }

  @override
  Future<PluginSourcePage> browseSource(
    String id,
    String? collectionId,
    int page,
  ) async {
    browsed.add((id, collectionId, page));
    if (collectionId == 'album') {
      return PluginSourcePage(tracks: [_track, _secondTrack], hasMore: false);
    }
    return PluginSourcePage(
      tracks: const [],
      hasMore: page == 1,
      collections: [
        if (page == 1)
          PluginSourceCollection.fromMap({
            'id': 'album',
            'title': 'Provider album',
            'kind': 'album',
            'subtitle': 'Artist',
          }),
      ],
    );
  }

  final _track = PluginSourceTrack.fromMap({
    'id': 'the-track',
    'title': 'Found track',
    'artist': 'Artist',
    'album': '',
    'durationMs': 0,
  });

  final _secondTrack = PluginSourceTrack.fromMap({
    'id': 'second-track',
    'title': 'Second track',
    'artist': 'Artist',
    'album': '',
    'durationMs': 0,
  });

  @override
  Future<void> playSource(
    String id,
    PluginSourceTrack track, {
    PluginSourcePage? page,
    int? next,
    String? query,
    String? collectionId,
  }) async {
    played.add((id, track.id));
  }

  @override
  Future<void> submitSourceQueue(
    String id,
    List<PluginSourceTrack> tracks,
    PluginSourceQueueMode mode,
  ) async {
    queued.add((id, tracks.map((track) => track.id).toList(), mode));
  }

  @override
  Future<void> close() async {}
}
