import 'dart:async';
import 'dart:convert';

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/cloud/cloud_connection_sheet.dart';
import 'package:echo_mobile/features/cloud/cloud_sources_pane.dart';
import 'package:echo_mobile/features/navidrome/navidrome_account.dart';
import 'package:echo_mobile/features/navidrome/navidrome_actions.dart';
import 'package:echo_mobile/features/navidrome/navidrome_lyrics.dart';
import 'package:echo_mobile/features/navidrome/navidrome_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_cloud_library.dart';
import 'package:echo_mobile/preview/sample_navidrome.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'Navidrome enhanced lyrics preserve UTF-8 cues, offsets and translations',
    () {
      final result = parseNavidromeLyrics(
        NavidromeLyricsData(
          structured: [
            jsonEncode({
              'kind': 'main',
              'lang': 'kor',
              'synced': true,
              'offset': 100,
              'line': [
                {'start': 1000, 'value': '눈을'},
              ],
              'cueLine': [
                {
                  'index': 0,
                  'value': '눈을',
                  'cue': [
                    {'start': 1000, 'end': 1300, 'byteStart': 0, 'byteEnd': 2},
                    {'start': 1300, 'end': 1500, 'byteStart': 3, 'byteEnd': 5},
                  ],
                },
              ],
            }),
            jsonEncode({
              'kind': 'translation',
              'lang': 'en',
              'synced': true,
              'line': [
                {'start': 900, 'value': 'Eyes'},
              ],
            }),
          ],
        ),
      );
      expect(result.single.at.inMilliseconds, 900);
      expect(result.single.words.map((word) => word.text), ['눈', '을']);
      expect(result.single.translation, 'Eyes');
      expect(
        parseNavidromeLyrics(
          const NavidromeLyricsData(text: 'Plain'),
        ).single.at.isNegative,
        true,
      );
    },
  );

  test(
    'Navidrome keeps valid cue indices, sorts lines, and offers multiple translations',
    () {
      final result = parseNavidromeLyrics(
        NavidromeLyricsData(
          structured: [
            '{"kind":"main","lang":{},"offset":[],"line":"bad"}',
            jsonEncode({
              'kind': 'main',
              'lang': 'ja',
              'synced': true,
              'line': [
                null,
                {'start': 2000, 'value': '後'},
                {'start': 1000, 'value': '先'},
              ],
              'cueLine': [
                {
                  'index': 1,
                  'value': '後',
                  'cue': [
                    {'start': 2000, 'end': 2200, 'byteStart': 0, 'byteEnd': 2},
                  ],
                },
              ],
            }),
            jsonEncode({
              'kind': 'translation',
              'lang': 'en',
              'synced': true,
              'line': [
                {'start': 1100, 'value': 'First'},
                {'start': 2000, 'value': 'Second'},
              ],
            }),
            jsonEncode({
              'kind': 'translation',
              'lang': 'zh',
              'synced': false,
              'line': [
                {'value': '第一句'},
                {'value': '第二句'},
              ],
            }),
          ],
        ),
      );
      expect(result.map((row) => row.text), ['先', '後']);
      expect(result.last.words.single.text, '後');
      expect(result.first.translationFor('en'), 'First');
      expect(result.last.translationFor('zh'), '第二句');
    },
  );

  testWidgets('searches saved songs and saves per-source offline settings', (
    tester,
  ) async {
    final queries = <String>[];
    Map<Object?, Object?> policy = {'wifiOnly': false, 'favorites': false};
    _mockCloud((call) async {
      final args = call.arguments as Map;
      expect(args['id'], _testSource.id);
      if (call.method == 'navidromeOfflinePolicy') {
        if (args.containsKey('wifiOnly')) {
          policy = {
            'wifiOnly': args['wifiOnly'],
            'favorites': args['favorites'],
          };
        }
        return policy;
      }
      expect(call.method, 'navidromePage');
      expect(args['view'], 'offline');
      final query = args['query'] as String;
      queries.add(query);
      return {
        'entries': [if (query == 'Blue') _queueTrack(1, 'Blue in Green')],
      };
    });
    await tester.pumpWidget(
      _testApp(
        const NavidromePage(
          library: NavidromeLibrary(),
          source: _testSource,
          detail: NavidromeView.offline,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Blue');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(queries, ['', 'Blue']);
    expect(find.text('Blue in Green'), findsOneWidget);

    await tester.tap(find.byTooltip('Offline settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Only download on Wi-Fi'));
    await tester.tap(find.text('Sync offline favorites'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(policy, {'wifiOnly': true, 'favorites': true});
  });

  testWidgets('opens the Navidrome playlist and keeps repeated entries', (
    tester,
  ) async {
    final cloud = SampleCloudLibrary();
    final player = PlayerController();
    addTearDown(player.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: echoTheme(Brightness.light),
        builder: (_, child) => PlayerScope(player: player, child: child!),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudSourcesPane(
              library: cloud,
              navidrome: SampleNavidrome(cloud),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demo Navidrome'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Playlists'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jazz collection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('So What'));
    await tester.pump();
    expect(player.track?.title, 'So What');
    expect(player.sampleQueue.map((track) => track.title), [
      'Blue in Green',
      'So What',
      'Blue in Green',
    ]);
    player.toggle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('plays beyond the visible page and keeps the selected repeat', (
    tester,
  ) async {
    final player = PlayerController();
    addTearDown(player.dispose);
    final rows = [
      for (var index = 0; index < 65; index++)
        {
          'index': index,
          'key': index == 2 ? '0' : '$index',
          'id': 'cloud:navidrome-test:${index == 2 ? 0 : index}',
          'name': index == 0 || index == 2 ? 'Repeated track' : 'Track $index',
          'title': index == 0 || index == 2 ? 'Repeated track' : 'Track $index',
          'durationMs': 180000,
        },
    ];
    final selectedIndices = <int>[];
    var changeRevision = true;
    _mockCloud((call) async {
      expect(call.method, 'navidromePage');
      expect(call.arguments['view'], 'playlistTracks');
      final index = call.arguments['queueIndex'] as int?;
      if (index != null) selectedIndices.add(index);
      return {
        'entries': index == null ? rows.take(60).toList() : rows,
        if (index == null) 'next': 60,
        'revision': index != null && changeRevision ? 'changed' : 'original',
      };
    });
    await tester.pumpWidget(
      _testApp(
        const NavidromePage(
          library: NavidromeLibrary(),
          source: _testSource,
          detail: NavidromeView.playlistTracks,
          parent: NavidromeRow(key: 'playlist', name: 'Long playlist'),
        ),
        player: player,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repeated track').last);
    await tester.pumpAndSettle();
    expect(player.sampleQueue, isEmpty);

    changeRevision = false;
    await tester.tap(find.text('Repeated track').last);
    await tester.pump();
    expect(selectedIndices, [2, 2]);
    expect(player.sampleQueueIndex, 2);
    expect(player.sampleQueue, hasLength(65));
    expect(player.sampleQueue.last.title, 'Track 64');
    player.toggle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Navidrome searches all pages and preserves the query on cancel',
    (t) async {
      final player = PlayerController();
      addTearDown(player.dispose);
      final writes = <MethodCall>[];
      final reads = <String>[];
      final latePage = Completer<Object?>();
      _mockCloud((call) async {
        if (call.method == 'navidromeChange') {
          writes.add(call);
          return 'created';
        }
        if (call.arguments['view'] == 'playlistTracks') {
          return {
            'entries': [
              {
                'key': 'track-1',
                'id': 'cloud:navidrome-test:track-1',
                'name': 'First',
                'title': 'First',
                'durationMs': 90000,
              },
            ],
          };
        }
        final q = call.arguments['query'] as String;
        reads.add(q);
        if (q == 'Old') return latePage.future;
        return {
          if (q.isEmpty) 'next': 60,
          'entries': [
            if (q.isEmpty) {'key': 'home', 'name': 'Home playlist'},
            if (q == 'Train')
              {'key': 'other', 'name': 'Train locked', 'owner': 'someone else'},
            if (q == 'Train')
              {'key': 'smart', 'name': 'Train smart', 'readOnly': true},
            if (q == 'Run')
              {'key': 'run', 'name': 'Run far away', 'owner': 'listener'},
          ],
        };
      });
      await t.pumpWidget(
        _testApp(
          const NavidromePage(
            library: NavidromeLibrary(),
            source: CloudSource(
              id: 'navidrome-test',
              name: 'Music at home',
              provider: CloudProvider.navidrome,
              username: 'listener',
            ),
            detail: NavidromeView.playlistTracks,
            parent: NavidromeRow(key: 'p1', name: 'Cloud list'),
          ),
          player: player,
        ),
      );
      await t.pumpAndSettle();
      Future<void> open() async {
        await t.tap(find.byType(PopupMenuButton<String>).last);
        await t.pumpAndSettle();
        await t.tap(find.text('Add to playlist'));
        await t.pumpAndSettle();
        expect(find.text('Home playlist'), findsOneWidget);
        expect(find.text('Music at home'), findsOneWidget);
      }

      final input = find.byType(TextField).last;
      await open();
      await t.enterText(input, 'Old');
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Home playlist'), findsNothing);
      await t.enterText(input, 'Train');
      await t.pump(const Duration(milliseconds: 300));
      latePage.complete({
        'entries': [
          {'key': 'old', 'name': 'Late result'},
        ],
      });
      await t.pumpAndSettle();
      expect(find.text('Late result'), findsNothing);
      expect(find.text('Train locked'), findsNothing);
      expect(find.text('Train smart'), findsNothing);
      expect(find.text('No editable playlists found'), findsOneWidget);
      await t.tap(find.text('New playlist'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'Train');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(writes, isEmpty);
      expect(t.widget<TextField>(input).controller!.text, 'Train');
      await t.enterText(input, 'Run');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      await t.tap(find.text('Run far away'));
      await t.pumpAndSettle();
      expect(writes.single.arguments['action'], 'addSong');
      expect(writes.single.arguments['key'], 'run');
      expect(writes.single.arguments['song'], 'track-1');
      expect(reads, ['', 'Old', 'Train', 'Run']);
      await open();
      await t.enterText(input, 'Train');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      await t.tap(find.text('New playlist'));
      await t.pumpAndSettle();
      expect(writes, hasLength(1));
      await t.tap(find.text('Create'));
      await t.pumpAndSettle();
      expect(writes, hasLength(2));
      expect(writes.last.arguments['action'], 'createPlaylist');
      expect(writes.last.arguments['name'], 'Train');
      expect(writes.last.arguments['song'], 'track-1');
      expect(writes.last.arguments['id'], 'navidrome-test');
    },
  );

  testWidgets('server playlist edits only save a valid changed draft', (
    t,
  ) async {
    final saved = <String>[];
    await t.pumpWidget(
      _testApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final data = await navidromePlaylistOptions(
                  context,
                  'One',
                  '',
                  false,
                );
                if (data != null) saved.add(data.comment);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    bool enabled() =>
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed !=
        null;
    expect(enabled(), isFalse);
    await t.enterText(find.byType(TextFormField).first, '  ');
    await t.pump();
    expect(enabled(), isFalse);
    await t.enterText(find.byType(TextFormField).first, 'One');
    await t.enterText(find.byType(TextFormField).last, 'Only the comment');
    await t.pumpAndSettle();
    expect(enabled(), isTrue);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved, ['Only the comment']);
  });

  testWidgets('only offers editable playlists and retries the same offset', (
    tester,
  ) async {
    final offsets = <int>[];
    _mockCloud((call) async {
      expect(call.method, 'navidromePage');
      final offset = call.arguments['offset'] as int;
      offsets.add(offset);
      if (offset == 0) {
        return {
          'entries': [
            {'key': 'mine', 'name': 'My playlist', 'owner': 'listener'},
            {
              'key': 'smart',
              'name': 'Smart playlist',
              'owner': 'listener',
              'readOnly': true,
            },
            {'key': 'public', 'name': 'Public playlist', 'owner': 'other'},
          ],
          'next': 60,
        };
      }
      if (offsets.length == 2) throw PlatformException(code: 'network');
      return {
        'entries': [
          {'key': 'legacy', 'name': 'Legacy playlist'},
        ],
      };
    });
    String? picked;
    await tester.pumpWidget(
      _testApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = (await pickNavidromePlaylist(
                context,
                const NavidromeLibrary(),
                _testSource,
              ))?.id,
              child: const Text('Open picker'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    expect(find.text('My playlist'), findsOneWidget);
    expect(find.text('Smart playlist'), findsNothing);
    expect(find.text('Public playlist'), findsNothing);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(offsets, [0, 60, 60]);
    await tester.tap(find.text('Legacy playlist'));
    await tester.pumpAndSettle();
    expect(picked, 'legacy');
  });

  testWidgets('retries the failed account page and retains earlier rows', (
    tester,
  ) async {
    final offsets = <int>[];
    _mockCloud((call) async {
      expect(call.method, 'navidromeAccount');
      final offset = call.arguments['offset'] as int;
      offsets.add(offset);
      if (offsets.length == 2) throw PlatformException(code: 'network');
      return {
        'entries': [
          {'key': '$offset', 'name': 'Station $offset'},
        ],
        'position': 0,
        'index': 0,
        if (offset == 0) 'next': 60,
      };
    });
    await tester.pumpWidget(
      _testApp(
        const NavidromeAccountPage(
          library: NavidromeLibrary(),
          source: 'navidrome-test',
          view: NavidromeAccountView.radio,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(offsets, [0, 60, 60]);
    expect(find.text('Station 0'), findsOneWidget);
    expect(find.text('Station 60'), findsOneWidget);
  });

  testWidgets('connects with an API key and no username', (tester) async {
    final calls = <MethodCall>[];
    _mockCloud((call) async {
      calls.add(call);
      return null;
    });
    await tester.pumpWidget(
      _testApp(
        Scaffold(
          body: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () => showCloudConnectionSheet(
                  context,
                  SampleCloudLibrary(),
                  CloudProvider.navidrome,
                  navidrome: const NavidromeLibrary(),
                ),
                child: const Text('Connect'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'https://music.example.net',
    );
    await tester.enterText(find.byType(TextField).last, 'sample-key');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Test connection'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(calls.map((call) => call.method), [
      'testNavidrome',
      'saveNavidrome',
    ]);
    for (final call in calls) {
      expect(call.arguments['username'], '');
      expect(call.arguments['apiKey'], true);
    }
  });

  testWidgets('keeps the selected library when opening a genre', (
    tester,
  ) async {
    Map? genreRequest;
    _mockCloud((call) async {
      if (call.method == 'navidromeFolders') {
        return [
          {'key': '2', 'name': 'Jazz library'},
        ];
      }
      expect(call.method, 'navidromePage');
      final args = call.arguments as Map;
      switch (args['view']) {
        case 'genres':
          return {
            'entries': [
              {'key': 'Jazz / Fusion', 'name': 'Jazz / Fusion'},
            ],
          };
        case 'genreTracks':
          genreRequest = args;
          return {
            'entries': [_queueTrack(0, 'Fusion track')],
          };
        default:
          return {'entries': []};
      }
    });
    await tester.pumpWidget(
      _testApp(
        const NavidromePage(library: NavidromeLibrary(), source: _testSource),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('All libraries'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jazz library'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Genre'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jazz / Fusion'));
    await tester.pumpAndSettle();

    expect(genreRequest?['folder'], '2');
    expect(genreRequest?['key'], 'Jazz / Fusion');
    expect(find.text('Fusion track'), findsOneWidget);
  });

  testWidgets(
    'resumes a long server queue at the selected repeat and position',
    (tester) async {
      const current = 1075;
      final player = PlayerController();
      addTearDown(player.dispose);
      _mockCloud(
        (call) async => {
          'entries': [
            for (var index = 0; index < 1100; index++)
              _queueTrack(
                index == current ? 100 : index,
                index == current || index == 100 ? 'Repeat' : 'Track $index',
              ),
          ],
          'index': current,
          'position': 12000,
          'revision': 'server-queue-1',
        },
      );
      await tester.pumpWidget(
        _testApp(
          const NavidromeAccountPage(
            library: NavidromeLibrary(),
            source: 'navidrome-test',
            view: NavidromeAccountView.queue,
          ),
          player: player,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Save current queue to server'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Saving replaces the server queue with the current phone queue.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume from the server position'));
      await tester.pump();

      expect(player.sampleQueue, hasLength(1000));
      expect(player.sampleQueue.first.title, 'Repeat');
      expect(player.sampleQueueIndex, 975);
      expect(player.track?.title, 'Repeat');
      expect(player.position.inSeconds, 12);
      player.toggle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Map<String, Object> _queueTrack(int id, String title) => {
  'key': '$id',
  'id': 'cloud:navidrome-test:$id',
  'name': title,
  'title': title,
  'durationMs': 180000,
};

const _testSource = CloudSource(
  id: 'navidrome-test',
  provider: CloudProvider.navidrome,
  username: 'listener',
);

void _mockCloud(Future<Object?> Function(MethodCall call) handler) {
  const channel = MethodChannel('app.echo.platform/cloud');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

Widget _testApp(Widget home, {PlayerController? player}) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: echoTheme(Brightness.light),
  builder: player == null
      ? null
      : (_, child) => PlayerScope(player: player, child: child!),
  home: home,
);
