import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/pc_catalog_playback.dart';
import 'package:echo_mobile/features/library/unified_search_page.dart';
import 'package:echo_mobile/features/navidrome/navidrome_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _Player extends Fake implements LocalPlayback {
  @override
  Stream<LocalPlaybackSnapshot> get state => const Stream.empty();

  List<String> ids = [];
  int? selected;
  Map<String, Object?>? cursor;

  @override
  Future<void> play(
    String trackId, {
    required List<String> trackIds,
    int? startIndex,
    required Duration from,
    Map<String, Object?>? continuation,
  }) async {
    ids = trackIds;
    selected = startIndex;
    cursor = continuation;
  }

  @override
  Future<void> playLinkQueue(
    List<LocalLinkTrack> tracks, {
    Map<String, Object?>? continuation,
  }) async {
    ids = [for (final row in tracks) row.trackId];
    cursor = continuation;
  }

  @override
  Future<void> playCloud(
    String sourceId,
    List<CloudEntry> tracks, {
    required int index,
    required Duration from,
    Map<String, Object?>? continuation,
  }) async {
    ids = [for (final row in tracks) row.key];
    selected = index;
    cursor = continuation;
  }
}

Widget _app(PlayerController player, Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: echoTheme(Brightness.light),
  home: ConnectedDevice(
    name: null,
    sample: false,
    child: PlayerScope(player: player, child: child),
  ),
);

Map<String, Object> _row(int id) => {
  'id': '$id',
  'title': 'Song $id',
  'kind': 'track',
  'canPlay': true,
  'key': '$id',
  'name': 'Song $id',
  'artist': 'Test',
  'durationMs': 8000,
  'clipStartMs': 0,
  'clipEndMs': 0,
  'index': id,
};

void main() {
  testWidgets(
    'a search preview queues every hit and retains its own ranking cursor',
    (tester) async {
      const channel = MethodChannel('app.echo.platform/library');
      final messenger = tester.binding.defaultBinaryMessenger;
      final backend = _Player();
      final player = PlayerController(playback: backend);
      addTearDown(player.dispose);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'searchTrackWindow' => {
            'tracks': [for (var i = 0; i < 4; i++) _row(i)],
            'nextOffset': 4,
            'totalCount': 5,
          },
          'searchHistory' || 'searchMoments' => [],
          'searchAlbumWindow' => {'albums': [], 'totalCount': 0},
          'collection' => {'entries': [], 'total': 0},
          _ => null,
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        _app(
          player,
          UnifiedSearchPage(
            library: LocalMusicLibrary.device!,
            initialQuery: 'Song',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Song 3'));
      await tester.tap(find.text('Song 3'));
      await tester.pump();
      expect(backend.ids, ['0', '1', '2', '3']);
      expect(backend.selected, 3);
      expect(backend.cursor, {
        'query': 'Song',
        'cursor': 4,
        'search': 'tracks',
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Navidrome auto-loads once and tapping the tail during a slow read keeps the genre and folder',
    (tester) async {
      const channel = MethodChannel('app.echo.platform/cloud');
      final messenger = tester.binding.defaultBinaryMessenger;
      final backend = _Player();
      final player = PlayerController(playback: backend);
      final more = Completer<Map<String, Object>>();
      final offsets = <int>[];
      addTearDown(player.dispose);
      messenger.setMockMethodCallHandler(channel, (call) async {
        final offset = call.arguments['offset'] as int;
        offsets.add(offset);
        if (offset != 0) return more.future;
        return {
          'entries': [_row(0), _row(1)],
          'next': 2,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        _app(
          player,
          const NavidromePage(
            library: NavidromeLibrary(),
            source: CloudSource(
              id: 'navidrome-test',
              provider: CloudProvider.navidrome,
              username: 'test',
            ),
            detail: NavidromeView.genreTracks,
            parent: NavidromeRow(key: 'fusion', name: 'Fusion'),
            folder: 'studio',
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(offsets, [0, 2]);
      await tester.tap(find.text('Song 1'));
      await tester.pump();
      expect(backend.ids, ['0', '1']);
      expect(backend.selected, 1);
      expect(backend.cursor, containsPair('cursor', 2));
      expect(backend.cursor, containsPair('view', 'genreTracks'));
      expect(backend.cursor, containsPair('folder', 'studio'));
      expect(backend.cursor, containsPair('key', 'fusion'));
      more.complete({
        'entries': [_row(2)],
      });
      await tester.pumpAndSettle();
      expect(find.text('Song 2'), findsOneWidget);
      expect(offsets, [0, 2]);
      await tester.tap(find.text('Song 2'));
      await tester.pump();
      expect(backend.ids, ['0', '1', '2']);
      expect(backend.cursor, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final output in [
    'phone',
    'pc',
    'legacy',
    'legacyReadFailure',
    'phoneFiltered',
    'pcFiltered',
    'oldFiltered',
  ]) {
    test('PC catalog page boundary, duplicate and output $output', () async {
      final filters = output.endsWith('Filtered')
          ? encodeLinkFilters([
              {'Year': 2020},
              {'Genre': 'R&B'},
            ])
          : null;
      final writes = <Map<String, dynamic>>[];
      final reads = <int>[];
      final status = {
        'device': {'id': 'desktop', 'name': 'PC'},
        'capabilities': {
          'catalogPlayback': !output.startsWith('legacy'),
          'catalogPlaybackFilters': output == 'pcFiltered',
        },
        'playback': {'state': 'paused', 'positionMs': 0, 'durationMs': 8000},
      };
      final session = CompanionSession(
        LinkTarget.discovered(
          Uri.parse('http://192.168.1.2:26789'),
          LinkRole.player,
        ),
        client: MockClient((request) async {
          final uri = request.url;
          Object body = status;
          if (uri.path.endsWith('/command')) {
            writes.add(jsonDecode(request.body));
          } else if (uri.path.endsWith('/catalog')) {
            final page = int.parse(uri.queryParameters['page']!);
            expect(uri.queryParameters['q'], 'Song');
            expect(uri.queryParameters['parentId'], '22');
            expect(uri.queryParameters['sort'], 'playlistOrder');
            expect(uri.queryParameters['filters'], filters);
            reads.add(page);
            if (page == 2 && output == 'legacyReadFailure') {
              return http.Response('{"error":"library_busy"}', 503);
            }
            body = {
              'catalog': {
                'page': page,
                'total': 4,
                'pageSize': 2,
                'entries': [
                  for (final i in [page * 2 - 1, page * 2])
                    {..._row(i == 2 ? 1 : i), 'playlistItemId': 'entry:22:$i'},
                ],
              },
            };
          } else if (uri.path.endsWith('/stream')) {
            final id = uri.pathSegments[uri.pathSegments.length - 2];
            body = {
              'streamUrl': '/echo-link/media/grant$id',
              'track': _row(int.parse(id)),
            };
          }
          return http.Response(jsonEncode(body), 200);
        }),
      );
      addTearDown(session.close);
      await session.connect();
      final first = await session.catalog.browse(
        filters: filters,
        query: 'Song',
        parentId: '22',
        parentKind: LinkCatalogParent.playlist,
        sort: 'playlistOrder',
      );
      final backend = _Player();
      final player = PlayerController(playback: backend);
      addTearDown(player.dispose);
      final scope = PcCatalogPlayback(
        filters: filters,
        kind: LinkCatalogKind.songs,
        query: 'Song',
        sort: 'playlistOrder',
        parentKind: LinkCatalogParent.playlist,
        parentId: '22',
      );
      await scope.play(
        session: session,
        page: first,
        track: first.entries.last,
        current: () => true,
        phone: output.startsWith('phone') ? player : null,
      );
      if (output.startsWith('phone')) {
        expect(backend.ids, ['1']);
        final cursor = backend.cursor!;
        expect(cursor['page'], 2);
        expect(cursor['filters'], filters);
        expect(cursor.containsKey('url'), isFalse);
        expect(writes, isEmpty);
        final page = await PcCatalogPlayback.load(
          session,
          cursor,
          () => true,
          player,
        );
        expect((page['tracks'] as List).map((row) => row['trackId']), [
          '3',
          '4',
        ]);
        expect(page['continuation'], isNull);
        expect(reads, [1, 2]);
        await expectLater(
          PcCatalogPlayback.load(session, cursor, () => false, player),
          throwsA(isA<LinkException>()),
        );
        expect(reads, [1, 2]);
      } else if (output.startsWith('pc')) {
        expect(writes.single, {
          'command': 'playCatalog',
          'filters': ?filters,
          'output': 'pc',
          'kind': 'songs',
          'q': 'Song',
          'sort': 'playlistOrder',
          'page': 1,
          'parentKind': 'playlist',
          'parentId': '22',
          'trackId': '1',
          'playlistItemId': 'entry:22:2',
        });
        expect(reads, [1]);
      } else {
        expect(writes.single, {
          'command': 'queueReplace',
          'output': 'pc',
          'trackIds': [
            '1',
            '1',
            if (output != 'legacyReadFailure') ...['3', '4'],
          ],
          'startIndex': 1,
        });
        expect(reads, [1, 2]);
      }
    });
  }
}
