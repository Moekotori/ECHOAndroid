import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/hub/device_link_directory.dart';
import 'package:echo_mobile/features/connect/hub/link_device_page.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/pc_queue_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

http.Response _json(Object value, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), status);

Map<String, Object> _status(int zone, bool modern) => {
  'device': {'id': 'desktop', 'name': 'Desk'},
  'capabilities': {
    'activeZone': zone,
    'playbackZones': [1, 2],
    'playbackActions': ['moveQueueItem', 'removeQueueItem'],
    if (modern) ...{
      'pluginControl': true,
      'queueTrack': true,
      'randomQueue': true,
      'catalogPlayback': true,
    },
  },
  'playback': {
    'state': 'paused',
    'positionMs': 200,
    'durationMs': 60000,
    'queue': {'revision': 4, 'total': 5, 'currentQueueId': 'q:4'},
  },
};

CompanionSession _session(
  FutureOr<http.Response> Function(http.Request) respond, {
  bool paired = true,
  bool modern = true,
  Map<String, Object> Function(int zone)? playback,
}) => CompanionSession(
  LinkTarget.parse(
    paired
        ? 'echo://pair?host=127.0.0.1&pairingId=id&secret=sample'
        : 'http://127.0.0.1:26789',
  ),
  client: MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/pair')) {
      return _json({
        'apiVersion': 2,
        'clientId': 'phone',
        'accessToken': 'sample',
      });
    }
    if (paired && request.headers['Authorization'] != 'Bearer sample') {
      fail('Missing authorization');
    }
    if (path.endsWith('/status')) {
      final zone = int.parse(request.url.queryParameters['zone'] ?? '1');
      return _json({
        ..._status(zone, modern),
        if (playback != null) 'playback': playback(zone),
      });
    }
    return respond(request);
  }),
);

Future<RemoteController> _open(
  WidgetTester tester,
  CompanionSession session,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final remote = RemoteController()..setForeground(false);
  addTearDown(remote.dispose);
  remote.open(session, sample: false);
  await tester.pump();
  expect(remote.connectedDevice, isNotNull);
  return remote;
}

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: echoTheme(Brightness.light),
  home: child,
);

void main() {
  Map<String, Object> now(int instance, {int playlist = 1}) => {
    'state': 'paused',
    'epoch': 'desktop',
    'playbackId': 'desktop:$instance',
    'positionMs': 1800,
    'durationMs': 90000,
    'playlistRevision': playlist,
    'track': {
      'id': '9',
      'title': 'Item $instance',
      'artist': 'Test',
      'album': 'QA',
    },
    'nextTrack': 'Next $instance',
  };

  test(
    'current artwork is shared per instance and stale bytes cannot cross zones',
    () async {
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      var requests = 0;
      final session = _session((request) {
        expect(request.url.path, '/echo-link/v2/artwork/current');
        requests++;
        if (requests == 1) {
          expect(request.url.queryParameters['zone'], '2');
          started.complete();
          return reply.future;
        }
        return http.Response.bytes(
          [5, 6],
          200,
          headers: {'content-type': 'image/png'},
        );
      }, playback: (_) => now(1));
      addTearDown(session.close);
      await session.selectZone(2);
      final first = session.playingMedia!.artwork!;
      await started.future;
      await session.read();
      expect(identical(first, session.playingMedia!.artwork), isTrue);
      await session.selectZone(1);
      reply.complete(
        http.Response.bytes(
          [1, 2],
          200,
          headers: {'content-type': 'image/png'},
        ),
      );
      expect(await first, isNull);
      expect(await session.playingMedia!.artwork, [5, 6]);
      expect(requests, 2);
    },
  );

  test(
    'v1 artwork uses the session origin and renews expired grants by song',
    () async {
      final seen = <Uri>[];
      final session = _session(
        (request) {
          seen.add(request.url);
          return _json({
            'image': {
              'mime': 'image/jpeg',
              'bytes': base64Encode([3, 4]),
            },
          });
        },
        paired: false,
        playback: (_) => {
          ...now(1),
          'track': {
            'id': '9',
            'title': 'A',
            'artworkUrl': 'http://other.invalid/echo-link/v1/artwork/grant',
          },
        },
      );
      addTearDown(session.close);
      await session.connect();
      expect(await session.playingMedia!.artwork, [3, 4]);
      expect(seen.single.host, '127.0.0.1');
      expect(seen.single.path, '/echo-link/peer/v1/thumb');
      expect(seen.single.queryParameters, {
        'id': 'grant',
        'size': '320',
        'song': '9',
      });
    },
  );

  testWidgets('PC song changes replace the lyrics clock and reject old taps', (
    tester,
  ) async {
    var instance = 1;
    var reads = 0;
    final actions = <Map>[];
    final session = _session((request) {
      if (request.url.path.endsWith('/artwork/current')) return _json({}, 404);
      if (request.url.path.endsWith('/big-screen/lyrics')) {
        reads++;
        return _json({
          'kind': 'synced',
          'lyrics': '[00:01.250]Marker $instance\n[00:04.500]Seek $instance',
        });
      }
      final body = jsonDecode(request.body) as Map;
      actions.add(body);
      return _json({'ok': true, 'requestId': body['requestId']});
    }, playback: (_) => now(instance));
    final remote = await _open(tester, session);
    final directory = DeviceLinkDirectory(
      remote: remote,
      session: (_) => session,
    );
    addTearDown(directory.dispose);
    await tester.pumpWidget(
      _app(
        LinkDevicePage(
          remote: remote,
          directory: directory,
          peer: directory.connected!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Next 1'), findsOneWidget);
    await tester.tap(find.text('Lyrics'));
    await tester.pumpAndSettle();
    LyricsView view() => tester.widget<LyricsView>(find.byType(LyricsView));
    final old = view();
    expect(old.lines.first.at.inMilliseconds, 1250);
    expect(old.clock.value, 0);
    expect(old.clock.active, isFalse);
    remote.refresh();
    await tester.pumpAndSettle();
    expect(reads, 1);
    instance++;
    remote.refresh();
    await tester.pumpAndSettle();
    expect(view().lines.first.text, 'Marker 2');
    old.onSeek(const Duration(seconds: 2));
    await tester.pump();
    expect(actions, isEmpty);
    view().onSeek(view().lines.last.at);
    await tester.pumpAndSettle();
    expect(actions.single['playbackId'], 'desktop:2');
    expect(actions.single['positionMs'], 4500);
    expect(reads, 2);
  });

  testWidgets(
    'PC playlist revisions coalesce while unrelated snapshots keep the page',
    (tester) async {
      var revision = 1;
      var reads = 0;
      final session = _session((request) {
        reads++;
        return _json({
          'catalog': {
            'page': 1,
            'pageSize': 24,
            'total': 1,
            'entries': [
              {
                'kind': 'track',
                'id': '9',
                'title': 'Version $revision',
                'canPlay': true,
              },
            ],
          },
        });
      }, playback: (_) => now(1, playlist: revision));
      final remote = await _open(tester, session);
      await tester.pumpWidget(
        _app(
          PcCatalogPage(
            remote: remote,
            session: session,
            parentKind: LinkCatalogParent.playlist,
            parent: LinkCatalogEntry.fromJson({
              'kind': 'playlist',
              'id': '3',
              'title': 'QA',
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      remote.refresh();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(reads, 1);
      for (revision in [2, 3]) {
        remote.refresh();
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 210));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Version 3'), findsOneWidget);
    },
  );

  testWidgets(
    'reconnect restores an interrupted playlist read at the same revision',
    (tester) async {
      var offline = false;
      var reads = 0;
      final pending = Completer<http.Response>();
      final session = _session(
        (request) {
          if (++reads == 1) return pending.future;
          return _json({
            'catalog': {
              'page': 1,
              'pageSize': 24,
              'total': 1,
              'entries': [
                {'kind': 'track', 'id': '9', 'title': 'Recovered'},
              ],
            },
          });
        },
        playback: (_) {
          if (offline) throw http.ClientException('offline');
          return now(1);
        },
      );
      final remote = await _open(tester, session);
      await tester.pumpWidget(
        _app(
          PcCatalogPage(
            remote: remote,
            session: session,
            parentKind: LinkCatalogParent.playlist,
            parent: LinkCatalogEntry.fromJson({
              'kind': 'playlist',
              'id': '3',
              'title': 'QA',
            }),
          ),
        ),
      );
      await tester.pump();
      expect(reads, 1);
      offline = true;
      remote.refresh();
      await tester.pump();
      expect(remote.connectedDevice, isNull);
      pending.complete(_json({}, 503));
      await tester.pump();
      offline = false;
      remote.refresh();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Recovered'), findsOneWidget);
    },
  );

  testWidgets(
    'filtered PC catalog jumps directly to the selected page without playback',
    (tester) async {
      final calls = <Uri>[];
      final session = _session((request) {
        final url = request.url;
        calls.add(url);
        expect(request.method, 'GET');
        if (url.path.endsWith('/locate')) {
          expect(url.queryParameters['id'], '9');
          expect(url.queryParameters['filters'], '[{"Year":2020}]');
          return _json({'position': 104});
        }
        if (url.path.endsWith('/facets')) {
          expect(url.queryParameters['field'], 'Year');
          return _json({
            'values': [
              {'label': '2020', 'value': '2020'},
            ],
          });
        }
        expect(url.path, endsWith('/catalog'));
        final page = int.parse(url.queryParameters['page']!);
        return _json({
          'catalog': {
            'page': page,
            'pageSize': 50,
            'total': 150,
            'supportsLocate': true,
            'supportsBrowse': true,
            'entries': [
              for (var i = 0; i < 50; i++)
                {
                  'kind': 'track',
                  'id': page == 3 && i == 4 ? '9' : '${1000 + page * 50 + i}',
                  'title': 'Row $page-$i',
                  'canPlay': true,
                },
            ],
          },
        });
      }, playback: (_) => now(1));
      final remote = await _open(tester, session);
      await tester.pumpWidget(
        _app(PcCatalogPage(session: session, remote: remote)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Release year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2020'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(calls.last.queryParameters['filters'], '[{"Year":2020}]');
      await tester.tap(find.byTooltip('Show now playing'));
      await tester.pumpAndSettle();
      expect(calls.last.queryParameters['page'], '3');
      expect(calls.last.queryParameters['filters'], '[{"Year":2020}]');
      expect(calls.any((url) => url.queryParameters['page'] == '2'), isFalse);
      expect(find.text('Row 3-4'), findsOneWidget);
      expect(find.text('Row 3-3'), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await tester.pumpAndSettle();
      expect(find.text('Row 3-0'), findsOneWidget);
    },
  );

  test(
    'PC catalog keeps public filters, album facts and artist scope',
    () async {
      final session = _session((request) {
        final fields = request.url.queryParameters;
        if (request.url.path.endsWith('/locate')) {
          expect(fields['initial'], 'E');
          expect(fields['albumArtists'], '1');
          expect(fields['q'], 'Echo');
          return _json({'position': 0});
        }
        if (fields['kind'] == 'likedAlbums') expect(fields['sort'], 'yearDesc');
        if (fields['parentKind'] == 'album') {
          expect(fields['details'], '1');
          expect(fields['locale'], 'zh-Hant');
        }
        return _json({
          'catalog': {
            'page': 1,
            'pageSize': 50,
            'total': 0,
            'entries': [],
            'facts': {
              'discs': [1, 2],
            },
          },
        });
      });
      addTearDown(session.close);
      await session.connect();
      final catalog = session.catalog;
      await catalog.browse(kind: LinkCatalogKind.likedAlbums, sort: 'yearDesc');
      final page = await catalog.browse(
        parentKind: LinkCatalogParent.album,
        parentId: 'a',
        detailLocale: 'zh-Hant',
      );
      expect(page.facts?['discs'], [1, 2]);
      expect(
        await catalog.locate(
          kind: LinkCatalogKind.artists,
          initial: 'E',
          albumArtists: true,
          query: 'Echo',
        ),
        0,
      );
      expect(
        () => encodeLinkFilters(List.filled(33, 'Liked')),
        throwsA(isA<LinkException>()),
      );
      expect(
        () => encodeLinkFilters([
          {'Genre': '音' * 1400},
        ]),
        throwsA(isA<LinkException>()),
      );
      await expectLater(
        catalog.locate(kind: LinkCatalogKind.liked, random: true),
        throwsArgumentError,
      );
    },
  );

  test(
    'v1 commands use the selected zone, writes are never replayed',
    () async {
      final writes = <Object>[];
      final session = _session((request) {
        expect(request.url.path, '/echo-link/v1/playback/command');
        expect(request.url.queryParameters['zone'], '2');
        expect(request.method, 'POST');
        writes.add(jsonDecode(request.body));
        if (writes.length == 3) return _json({'error': 'stale_queue'}, 409);
        return _json(_status(2, true));
      });
      addTearDown(session.close);
      await session.selectZone(2);
      await session.queueTrack('91', next: false);
      await session.queueTrack('91', next: true);
      await expectLater(session.randomQueue(), throwsA(isA<LinkException>()));
      expect(writes, [
        for (final next in [false, true])
          {
            'command': 'queueTrack',
            'output': 'pc',
            'trackId': '91',
            'next': next,
          },
        {'command': 'randomQueue', 'output': 'pc'},
      ]);
    },
  );

  test(
    'old players, direct connections and read-only bridges respect grants',
    () async {
      final old = _session((_) => fail('unexpected request'), modern: false);
      addTearDown(old.close);
      await old.connect();
      await expectLater(old.randomQueue(), throwsA(isA<LinkException>()));
      await expectLater(
        old.queueTrack('1', next: true),
        throwsA(isA<LinkException>()),
      );
      final direct = _session((_) => fail('unexpected request'), paired: false);
      addTearDown(direct.close);
      expect((await direct.connect()).canQueueTrack, isTrue);
      await expectLater(direct.plugins.read(), throwsA(isA<LinkException>()));
      final bridge = LinkDevice.fromJson(
        _status(1, true),
        LinkRole.libraryOnly,
        LinkAuthorization.paired,
      );
      expect(
        bridge.canQueueTrack ||
            bridge.canRandomQueue ||
            bridge.canControlPlugins,
        isFalse,
      );
    },
  );

  test(
    'queue positions remain absolute on later pages and when moving across current',
    () {
      final page = LinkQueuePage.fromJson({
        'revision': 4,
        'page': 2,
        'pageSize': 24,
        'total': 60,
        'queueOffset': 24,
        'currentIndex': 30,
        'items': [
          {
            'queueId': 'q:25',
            'trackId': '1',
            'title': 'A',
            'artist': '',
            'durationMs': 1,
          },
        ],
      });
      expect(page.items.single.index, 24);
      expect(page.currentPage, 2);
      expect(page.nextPosition(24), 30);
      expect(page.nextPosition(30), isNull);
      expect(page.nextPosition(46), 31);
    },
  );

  testWidgets(
    'queue locates the current occurrence and confirms random replacement',
    (tester) async {
      final pages = <int>[];
      final writes = <Object>[];
      final session = _session((request) {
        if (request.url.path.endsWith('/queue')) {
          final page = int.parse(request.url.queryParameters['page']!);
          pages.add(page);
          return _json({
            'revision': 4,
            'page': page,
            'pageSize': 3,
            'total': 5,
            'currentIndex': 3,
            'currentQueueId': 'q:4',
            'items': [
              for (var i = (page - 1) * 3 + 1; i <= page * 3 && i <= 5; i++)
                {
                  'queueId': 'q:$i',
                  'trackId': '1',
                  'title': 'Row $i',
                  'artist': 'A',
                  'durationMs': 1000,
                },
            ],
          });
        }
        writes.add(jsonDecode(request.body));
        if (request.url.path.endsWith('/actions/playback')) {
          return _json({
            'ok': true,
            'requestId': jsonDecode(request.body)['requestId'],
          });
        }
        return _json(_status(1, true));
      });
      final remote = await _open(tester, session);
      await tester.pumpWidget(
        _app(PcQueuePage(remote: remote, session: session)),
      );
      await tester.pumpAndSettle();
      expect(pages, [1, 2]);
      expect(find.text('Row 4'), findsOneWidget);
      await tester.tap(find.byType(PopupMenuButton<int>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to end'));
      await tester.pumpAndSettle();
      expect(writes.single, containsPair('targetIndex', 4));
      expect(writes.single, containsPair('queueId', 'q:4'));
      await tester.tap(find.byTooltip('Generate random queue'));
      await tester.pumpAndSettle();
      expect(writes, hasLength(1));
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(writes.last, {'command': 'randomQueue', 'output': 'pc'});
    },
  );

  test(
    'plugin requests follow the selected zone and reject a late reply',
    () async {
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      final session = _session((request) {
        expect(request.url.path, '/echo-link/v2/plugins');
        expect(request.url.queryParameters['zone'], '2');
        started.complete();
        return reply.future;
      });
      addTearDown(session.close);
      await session.selectZone(2);
      final reading = session.plugins.read();
      await started.future;
      await session.selectZone(1);
      reply.complete(_json({'plugins': []}));
      await expectLater(
        reading,
        throwsA(
          isA<LinkException>().having((e) => e.code, 'code', 'zone_changed'),
        ),
      );
    },
  );

  testWidgets(
    'plugins require approval and report desktop state after acceptance',
    (tester) async {
      var reads = 0;
      var writes = 0;
      final session = _session((request) {
        expect(request.url.path, '/echo-link/v2/plugins');
        if (request.method == 'PUT') {
          writes++;
          expect(jsonDecode(request.body), {'id': 'one', 'enabled': true});
          return _json({'accepted': true}, 202);
        }
        reads++;
        return _json({
          'plugins': [
            for (final id in ['one', 'two'])
              {
                'id': id,
                'title': id,
                'version': '1',
                'approved': id == 'one',
                'busy': reads == 2,
                'enabled': reads > 2 && id == 'one',
              },
          ],
        });
      });
      final remote = await _open(tester, session);
      final directory = DeviceLinkDirectory(
        remote: remote,
        session: (_) => session,
      );
      addTearDown(directory.dispose);
      await tester.pumpWidget(
        _app(
          LinkDevicePage(
            remote: remote,
            directory: directory,
            peer: directory.connected!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('PC plugins'));
      await tester.pumpAndSettle();
      EchoSwitch first() =>
          tester.widget<EchoSwitch>(find.byType(EchoSwitch).first);
      expect(
        tester.widget<EchoSwitch>(find.byType(EchoSwitch).last).onChanged,
        isNull,
      );
      await tester.tap(find.text('one'));
      await tester.pump();
      expect(first().value, isFalse);
      expect(first().onChanged, isNull);
      await tester.pump(const Duration(milliseconds: 660));
      await tester.pumpAndSettle();
      expect(first().value, isTrue);
      expect(writes, 1);
      expect(reads, 3);
      remote.disconnect();
      await tester.pump();
      expect(find.byType(EchoSwitch), findsNothing);
    },
  );

  for (final modern in [true, false]) {
    testWidgets(
      'album order, old peer fallback and PC queue menu (modern=$modern)',
      (tester) async {
        final sorts = <String?>[];
        final writes = <Object>[];
        final session = _session((request) {
          if (request.url.path.endsWith('/catalog')) {
            final sort = request.url.queryParameters['sort'];
            sorts.add(sort);
            if (!modern && sort == 'albumOrder') {
              return _json({
                'error': {'code': 'invalid_peer_catalog_sort'},
              }, 400);
            }
            return _json({
              'catalog': {
                'total': 1,
                'page': 1,
                'pageSize': 24,
                'supportsSorting': true,
                'entries': [
                  {
                    'id': '9',
                    'title': 'Track',
                    'kind': 'track',
                    'canPlay': true,
                  },
                ],
              },
            });
          }
          writes.add(jsonDecode(request.body));
          return _json(_status(1, modern));
        }, modern: modern);
        final remote = await _open(tester, session);
        await tester.pumpWidget(
          _app(
            PcCatalogPage(
              remote: remote,
              session: session,
              parentKind: LinkCatalogParent.album,
              parent: LinkCatalogEntry.fromJson({
                'id': '1',
                'title': 'Album',
                'kind': 'album',
              }),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(sorts, ['albumOrder', if (!modern) 'titleAsc']);
        expect(find.text('Track'), findsOneWidget);
        final menu = find.byType(PopupMenuButton<String>);
        if (!modern) {
          expect(menu, findsOneWidget);
          return;
        }
        await tester.tap(menu.last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Play next on PC'));
        await tester.pumpAndSettle();
        expect(writes.single, {
          'command': 'queueTrack',
          'output': 'pc',
          'trackId': '9',
          'next': true,
        });
        await tester.tap(find.text('Track'));
        await tester.pumpAndSettle();
        expect(writes.last, containsPair('sort', 'albumOrder'));
      },
    );
  }
}
