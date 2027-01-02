import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/unified_search_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/search/global_search.dart';
import 'package:echo_mobile/features/search/search_shortcut.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('app.echo.platform/library');

  Future<void> open(
    WidgetTester tester,
    Future<Object?> Function(MethodCall) handler, {
    RemoteController? remote,
    List<SearchShortcut>? shortcuts,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      handler,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final player = PlayerController();
    addTearDown(player.dispose);
    final page = PlayerScope(
      player: player,
      child: UnifiedSearchPage(library: LocalMusicLibrary.device!),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectedDevice(
          name: null,
          sample: false,
          controller: remote,
          child: shortcuts == null
              ? page
              : GlobalSearchScope(
                  sections: GlobalSearchSections(shortcuts),
                  child: page,
                ),
        ),
      ),
    );
  }

  testWidgets(
    'saved ranges and point bookmarks keep distinct playback identities',
    (tester) async {
      const playback = MethodChannel('app.echo.platform/playback');
      final sent = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(playback, (
        call,
      ) async {
        expect(call.method, 'playMoment');
        sent.add(call.arguments);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          playback,
          null,
        ),
      );
      await open(tester, (call) async {
        if (call.method == 'searchTrackWindow') return tracks('Nothing', 0, 0);
        if (call.method == 'searchMoments') {
          expect((call.arguments as Map)['offset'], 0);
          return [
            {
              'id': 'ab:clip',
              'title': 'Q7 chorus',
              'track': 'First',
              'artist': 'Band',
              'position': 12000,
              'endMs': 28000,
            },
            {
              'id': 'song:4000',
              'title': 'Q7 point',
              'track': 'First',
              'artist': 'Band',
              'position': 4000,
            },
          ];
        }
        return empty(call);
      });
      await tester.enterText(find.byType(TextField), 'Q7');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('0:00:12 – 0:00:28', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.repeat_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.bookmark_outline));
      await tester.pumpAndSettle();
      expect(sent, [
        {'query': 'Q7', 'id': 'ab:clip'},
        {'query': 'Q7', 'id': 'song:4000'},
      ]);
    },
  );

  testWidgets('本机搜索翻过缓存容量后只重读回滚落点', (tester) async {
    final reads = <int>[];
    await open(tester, (call) async {
      if (call.method != 'searchTrackWindow') return empty(call);
      final offset = call.arguments['offset'] as int;
      final limit = call.arguments['limit'] as int;
      reads.add(offset);
      return tracks('Song', offset, limit, next: true, total: 1000000);
    });
    await tester.enterText(find.byType(TextField), 'Song');
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more').first);
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!;
    for (var n = 0; n < 9; n++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(reads, contains(400));
    reads.clear();
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(reads, [0, 4]);
    expect(find.text('Song 0'), findsOneWidget);
    expect(find.text('Song 5'), findsOneWidget);
  });

  testWidgets('first paint requests four rows and expansion reuses them', (
    tester,
  ) async {
    final windows = <(int, int)>[];
    await open(tester, (call) async {
      if (call.method == 'searchTrackWindow') {
        final args = call.arguments as Map;
        final offset = args['offset'] as int;
        final limit = args['limit'] as int;
        windows.add((offset, limit));
        return tracks('Song', offset, limit, next: offset + limit < 53);
      }
      return empty(call);
    });
    await tester.enterText(find.byType(TextField), 'Song');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(windows, [(0, 4)]);
    expect(find.text('Song 0'), findsOneWidget);
    expect(find.text('Song 4'), findsNothing);

    await tester.tap(find.text('Load more').first);
    await tester.pumpAndSettle();
    expect(windows, [(0, 4), (4, 46)]);
    expect(find.text('Song 4'), findsOneWidget);
    expect(find.text('Song 49', skipOffstage: false), findsNothing);

    // After expansion the bottom of the list fetches the next window automatically.
    await tester.scrollUntilVisible(
      find.text('Song 50'),
      460,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pumpAndSettle();
    expect(windows, [(0, 4), (4, 46), (50, 50)]);
    expect(find.text('Song 49'), findsOneWidget);
    expect(find.text('Song 50'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Albums'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Albums'));
    await tester.pump();
    expect(find.text('No results for “Song” in Albums'), findsOneWidget);
    expect(find.text('Show all categories'), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Tracks'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Tracks'));
    await tester.pumpAndSettle();
    expect(windows, [(0, 4), (4, 46), (50, 50)]);
    expect(find.text('Song 4'), findsOneWidget);
  });

  testWidgets(
    'searches Navidrome and indexed remote sources, with offline fallback',
    (tester) async {
      const cloud = MethodChannel('app.echo.platform/cloud');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(cloud, null));
      final requests = <(String, String, String)>[];
      Map<String, Object?> song(String id, String title) => {
        'id': id,
        'key': id,
        'name': title,
        'title': title,
      };
      messenger.setMockMethodCallHandler(cloud, (call) async {
        final args = call.arguments as Map? ?? {};
        final id = args['id'] as String?;
        switch (call.method) {
          case 'sources':
            return {
              'entries': [
                {'id': 'server', 'kind': 'navidrome', 'name': 'Music server'},
                {'id': 'nas', 'kind': 'smb', 'name': 'Indexed NAS'},
                {'id': 'drive', 'kind': 'webDav', 'name': 'Unindexed drive'},
              ],
            };
          case 'cloudIndexStatus':
            return {'count': 0, 'scanned': 0, 'indexedAt': id == 'nas' ? 1 : 0};
          case 'cloudIndexedTracks':
            requests.add((id!, 'index', args['query'] as String));
            return {
              'entries': [song('nas-song', 'Song from NAS')],
            };
          case 'navidromePage':
            final view = args['view'] as String;
            requests.add((id!, view, args['query'] as String));
            if (view == 'tracks') throw PlatformException(code: 'network');
            return {
              'entries': [
                if (view == 'offline') song('offline-song', 'Downloaded Song'),
              ],
            };
          default:
            throw MissingPluginException(call.method);
        }
      });
      await open(
        tester,
        (call) async => call.method == 'searchTrackWindow'
            ? {'tracks': [], 'totalCount': 0}
            : empty(call),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Song');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text('Downloaded Song'), findsOneWidget);
      expect(find.text('Song from NAS'), findsOneWidget);
      expect(
        requests,
        containsAll([
          ('server', 'tracks', 'Song'),
          ('server', 'offline', 'Song'),
          ('nas', 'index', 'Song'),
        ]),
      );
      expect(requests.where((request) => request.$1 == 'drive'), isEmpty);

      await tester.tap(find.byTooltip('Sources'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Indexed NAS'));
      await tester.pumpAndSettle();
      expect(find.text('Song from NAS'), findsOneWidget);
      expect(find.text('Downloaded Song'), findsNothing);
    },
  );

  testWidgets(
    'committed input cancels obsolete work and ignores late results',
    (tester) async {
      final oldPage = Completer<Object?>();
      final requested = <String>[];
      final cancelled = <int>[];
      int? oldId;
      await open(tester, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'cancelSearchWindow') {
          cancelled.add(args['id'] as int);
          return null;
        }
        if (call.method != 'searchTrackWindow') return empty(call);
        final term = args['query'] as String;
        requested.add(term);
        if (term == 'Old') {
          oldId = args['id'] as int;
          return oldPage.future;
        }
        return tracks(term, 0, 1);
      });
      await tester.tap(find.widgetWithText(ChoiceChip, 'Tracks'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Old');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(requested, ['Old']);

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'xin',
          composing: TextRange(start: 0, end: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(requested, ['Old']);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(text: '新'),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(requested, ['Old', '新']);
      expect(cancelled, [oldId]);
      expect(find.text('新 0'), findsOneWidget);

      oldPage.complete(tracks('Old', 0, 1));
      await tester.pumpAndSettle();
      expect(find.text('Old 0'), findsNothing);
      expect(find.text('新 0'), findsOneWidget);
    },
  );

  testWidgets(
    'computer-only album search uses the connected catalog and keeps local queries idle',
    (tester) async {
      final remote = RemoteController();
      addTearDown(remote.dispose);
      final queries = <Map<String, String>>[];
      final session = CompanionSession(
        LinkTarget.parse('192.168.1.2'),
        client: MockClient((request) async {
          if (request.url.path == '/echo-link/peer/v1/catalog') {
            queries.add(request.url.queryParameters);
            return http.Response(
              jsonEncode({
                'catalog': {
                  'total': 1,
                  'page': 1,
                  'pageSize': 50,
                  'entries': [
                    {'id': 'album-1', 'kind': 'album', 'title': 'Echo album'},
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(
            '{"device":{"name":"Studio PC"},"playback":{"state":"paused",'
            '"positionMs":0,"durationMs":1000}}',
            200,
          );
        }),
      );
      remote.open(session, sample: false);
      var localAlbumRequests = 0;
      await open(tester, (call) async {
        if (call.method == 'searchAlbumWindow') localAlbumRequests++;
        return empty(call);
      }, remote: remote);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sources'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Studio PC'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Albums'));
      await tester.enterText(find.byType(TextField), 'Echo');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(queries, [
        {'kind': 'albums', 'page': '1', 'q': 'Echo'},
      ]);
      expect(localAlbumRequests, 0);
      expect(find.text('Echo album'), findsOneWidget);

      remote.disconnect();
      await tester.pumpAndSettle();
      expect(find.text('Echo album'), findsNothing);
      expect(localAlbumRequests, 1);
    },
  );

  testWidgets(
    'a failed continuation keeps matches and retries the same cursor',
    (tester) async {
      final cursors = <int>[];
      await open(tester, (call) async {
        if (call.method != 'searchTrackWindow') return empty(call);
        final offset = (call.arguments as Map)['offset'] as int;
        cursors.add(offset);
        if (cursors.length == 2) throw PlatformException(code: 'busy');
        return tracks('Song', offset, offset == 0 ? 4 : 1, next: offset == 0);
      });
      await tester.enterText(find.byType(TextField), 'Song');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Song 0'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(cursors, [0, 4, 4]);
      expect(find.text('Song 0'), findsOneWidget);
      expect(find.text('Song 4'), findsOneWidget);
    },
  );

  testWidgets(
    'empty groups collapse into one message and submitted terms are reusable',
    (tester) async {
      final history = <String>[];
      final queries = <String>[];
      await open(tester, (call) async {
        if (call.method == 'searchHistory') {
          final args = call.arguments as Map;
          if (args['record'] case final String term) {
            history.remove(term);
            history.insert(0, term);
          }
          if (args['clear'] == true) history.clear();
          return history;
        }
        if (call.method == 'searchTrackWindow') {
          queries.add((call.arguments as Map)['query'] as String);
          return tracks('', 0, 0);
        }
        return empty(call);
      });
      await tester.enterText(find.byType(TextField), 'Missing');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('No results'), findsOneWidget);
      expect(find.text('On this device · Tracks'), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text('Recent searches'), findsOneWidget);
      await tester.tap(find.text('Missing'));
      await tester.pumpAndSettle();
      expect(queries, ['Missing', 'Missing']);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear history'));
      await tester.pumpAndSettle();
      expect(history, isEmpty);
      expect(find.text('Missing'), findsNothing);
    },
  );
  testWidgets(
    'empty category broadens within the same source and keeps the query',
    (tester) async {
      final songQueries = <String>[];
      await open(tester, (call) async {
        if (call.method == 'searchTrackWindow') {
          songQueries.add(call.arguments['query'] as String);
          return tracks('Chengdu', 0, 1);
        }
        return empty(call);
      });
      await tester.tap(find.widgetWithText(ChoiceChip, 'Albums'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Chengdu');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('No results for “Chengdu” in Albums'), findsOneWidget);
      expect(songQueries, isEmpty);
      await tester.tap(find.text('Show all categories'));
      await tester.pumpAndSettle();
      expect(songQueries, ['Chengdu']);
      expect(find.text('Chengdu 0'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Chengdu',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All'))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets('app shortcuts suppress the empty state in global search', (
    tester,
  ) async {
    var opened = false;
    await open(
      tester,
      (call) async =>
          call.method == 'searchTrackWindow' ? tracks('', 0, 0) : empty(call),
      shortcuts: [
        SearchShortcut(
          label: 'Radio',
          icon: Icons.radio,
          onOpen: (_) => opened = true,
        ),
      ],
    );
    await tester.enterText(find.byType(TextField), 'radio');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsNothing);
    await tester.tap(find.text('Radio'));
    expect(opened, isTrue);
  });
}

Map<String, Object?> tracks(
  String title,
  int offset,
  int limit, {
  bool next = false,
  int total = 53,
}) => {
  'tracks': [
    for (var i = offset; i < (offset + limit).clamp(0, total); i++)
      {
        'id': 'track-$i',
        'title': '$title $i',
        'artist': 'Artist',
        'durationMs': 100,
        'clipStartMs': 0,
        'clipEndMs': 0,
      },
  ],
  'totalCount': offset + limit + (next ? 1 : 0),
  'nextOffset': next ? offset + limit : null,
};

Object? empty(MethodCall call) => switch (call.method) {
  'searchAlbumWindow' => {'albums': [], 'totalCount': 0},
  'collection' => {'entries': [], 'total': 0},
  'searchMoments' => [],
  'searchHistory' => [],
  'cancelSearchWindow' => null,
  _ => throw MissingPluginException(call.method),
};
