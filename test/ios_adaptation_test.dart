import 'dart:async';

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/home/ios_home_sections.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/library/ios_library_model.dart';
import 'package:echo_mobile/features/library/ios_library_sources.dart';
import 'package:echo_mobile/features/library/ios_playlist.dart';
import 'package:echo_mobile/features/lyrics/ios_local_lyrics.dart';
import 'package:echo_mobile/features/settings/settings_catalog.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/generated/app_localizations_en.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Playback extends Fake implements LocalPlayback {
  final events = StreamController<LocalPlaybackSnapshot>.broadcast(sync: true);
  @override
  Stream<LocalPlaybackSnapshot> get state => events.stream;
  ({List<String> ids, int? index})? started;
  (bool, bool)? policy;
  bool? mixed;
  @override
  Future<void> play(
    String trackId, {
    required List<String> trackIds,
    int? startIndex,
    required Duration from,
    Map<String, Object?>? continuation,
  }) async {
    started = (ids: trackIds, index: startIndex);
  }

  @override
  Future<void> setMixWithOtherApps(bool enabled) async {
    mixed = enabled;
  }

  @override
  Future<void> setAudioRoutePolicy({
    required bool pauseOnDisconnect,
    required bool resumeOnReconnect,
  }) async {
    policy = (pauseOnDisconnect, resumeOnReconnect);
  }

  @override
  Future<void> setPlaybackDsp({
    required bool equalizerEnabled,
    required List<double> gainsDb,
    List<PlaybackParametricBand> parametricBands = const [],
    required double preampDb,
    required PlaybackDspOptions options,
  }) async {}
}

const _rows = [
  {
    'id': 'abc',
    'title': 'First movement',
    'artist': 'Echo Ensemble',
    'album': 'Morning',
    'albumArtist': 'Various',
    'genre': 'Classical',
    'originalName': 'voice.flac',
    'fileName': 'stored.flac',
    'codec': 'FLAC',
    'sampleRateHz': 96000,
    'bitsPerChannel': 24,
    'durationMs': 189000,
  },
  {
    'id': 'gone',
    'title': 'Gone',
    'available': false,
    'artist': 'Echo Ensemble',
  },
  {
    'id': 'def',
    'title': 'Last movement',
    'artist': 'Another artist',
    'album': 'Morning',
    'albumArtist': 'Various',
    'durationMs': 210000,
    'codec': 'MP3',
  },
];

const _catalog = {
  'tracks': _rows,
  'favorites': ['abc'],
  'recent': ['abc', 'gone'],
  'playlists': [
    {
      'id': 'mix',
      'name': 'Morning mix',
      'trackIds': ['abc', 'gone', 'abc', 'def'],
    },
  ],
};

class _Harness {
  final playback = _Playback();
  final calls = <MethodCall>[];
  late MockStreamHandlerEventSink catalog;
  late MockStreamHandlerEventSink incoming;
  late MockStreamHandlerEventSink pairing;
  int subscriptions = 0;

  Future<void> launch(WidgetTester tester, {bool onboarding = false}) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in [
      'ios-audio-files/state',
      'ios-audio-files/open',
      'link/pairing',
      'link/discovery',
    ]) {
      final channel = EventChannel('app.echo.platform/$name');
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            switch (name) {
              case 'ios-audio-files/state':
                subscriptions++;
                catalog = sink;
                sink.success(onboarding ? {'tracks': []} : _catalog);
              case 'ios-audio-files/open':
                incoming = sink;
              case 'link/pairing':
                pairing = sink;
              default:
                sink.success([]);
            }
          },
        ),
      );
      addTearDown(() => messenger.setMockStreamHandler(channel, null));
    }
    for (final name in [
      'ios-audio-files',
      'library',
      'link',
      'playback',
      'broadcast',
    ]) {
      final channel = MethodChannel('app.echo.platform/$name');
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'supported' => true,
          'stations' => [
            {
              'id': 'one',
              'url': 'https://example.org/live',
              'name': 'Radio',
              'genre': 'Talk',
              'favorite': false,
            },
          ],
          'feeds' => [
            {'id': 'show', 'title': 'Podcast', 'author': 'Example'},
          ],
          'episodes' => {
            'hasNext': false,
            'episodes': [
              {
                'id': 'podcast:show:1',
                'title': 'First',
                'publishedMs': 0,
                'durationMs': 5000,
                'positionMs': 1000,
                'played': false,
              },
            ],
          },
          'catalog' => _catalog,
          'replacePlaylist' => 'mix',
          'importFolder' || 'importFiles' => 2,
          'resolveDocuments' =>
            call.arguments['accept'] == true ? ['def'] : null,
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(playback.events.close);
    await tester.binding.setSurfaceSize(const Size(375, 812));
    await tester.pumpWidget(
      EchoApp(
        playback: playback,
        settings: SettingsController(
          initial: {'onboarded': !onboarding, 'motion': '关闭'},
        ),
      ),
    );
    await step(tester);
  }

  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  test(
    'Files index groups guests, searches metadata and preserves duplicate order',
    () {
      final index = IosTrackIndex(_rows, const ['abc']);
      expect(index.albums.length, 2);
      expect(index.tracks.first.quality.badge, '24/96');
      expect(index.added.map((t) => t.id), ['def', 'abc']);
      expect(index.search(['morning', 'ensemble']).single.id, 'abc');
      expect(index.search(['voice.flac']).single.id, 'abc');
      expect(index.search(['gone']), isEmpty);
      expect(
        index
            .available(index.resolve(['abc', 'gone', 'abc', 'def']))
            .map((t) => t.id),
        ['abc', 'abc', 'def'],
      );
      expect(matchIosPlaylist('voice.flac\nstored.flac', _rows).ids, [
        'abc',
        'abc',
      ]);
      expect(
        matchIosPlaylist('./#1? take.flac\n./%231%3F%20take.flac', [
          {..._rows.first, 'originalName': '#1? take.flac'},
        ]).ids,
        ['abc', 'abc'],
      );
    },
  );

  test(
    'Offset is applied after CUE slicing and stays out of untimed lines',
    () {
      final document = IosLocalLyrics({
        'offsetMs': -250,
        'startMs': 1000,
        'selected': [
          {
            'role': 'primary',
            'name': 'album.lrc',
            'whole': '1',
            'text': '[00:01.12]A\n[00:02.50]B',
          },
        ],
      });
      expect(
        document.adjusted(document.selected).map((l) => l.at.inMilliseconds),
        [0, 1250],
      );
      final plain = IosLocalLyrics({
        'offsetMs': 900,
        'selected': [
          {'role': 'primary', 'name': 'notes.txt', 'text': 'Words'},
        ],
      });
      expect(plain.adjusted(plain.selected).single.at.isNegative, isTrue);
    },
  );

  testWidgets('iOS exposes Files settings and keeps PC presence opt-in', (
    tester,
  ) async {
    final l = AppLocalizationsEn();
    final pages = settingsCatalog(l);
    expect(pages, contains('library'));
    expect(pages, isNot(contains('backup')));
    expect(pages, isNot(contains('plugins')));
    expect(settingPageAvailable('lastfm'), isFalse);
    expect(settingPageAvailable('permissions'), isFalse);
    final labels = pages['library']!.sections
        .expand((s) => s.rows)
        .map((r) => r.label);
    expect(
      labels,
      containsAll([l.iosImportFolder, l.iosImportAudio, l.showFormatTags]),
    );
    expect(labels, isNot(contains(l.scanRulesTitle)));
    final remote = RemoteController(defaultPhonePresence: false);
    expect(remote.phonePresenceEnabled, isFalse);
    remote.dispose();
  }, variant: ios);

  testWidgets(
    'iPhone home and Files share a single catalog and search library music',
    (tester) async {
      final h = _Harness();
      await h.launch(tester);
      expect(find.byType(IosHomeSections), findsOneWidget);
      expect(find.text('Recently added'), findsOneWidget);
      final settings = SettingsScope.read(
        tester.element(find.byType(IosHomeSections)),
      );
      expect(find.text('24/96'), findsWidgets);
      settings.set('formatTags', false);
      await h.step(tester);
      expect(find.text('24/96'), findsNothing);
      settings.set('formatTags', true);
      await h.step(tester);
      expect(find.text('24/96'), findsWidgets);
      expect(h.playback.mixed, isFalse);
      expect(h.playback.policy, (true, false));
      await tester.tap(find.byIcon(Icons.search_rounded).first);
      await h.step(tester);
      await tester.enterText(
        find.byType(EditableText).first,
        'morning ensemble',
      );
      await h.step(tester);
      expect(find.text('First movement'), findsOneWidget);
      await tester.tap(find.text('First movement'));
      await h.step(tester);
      expect(h.playback.started?.ids, ['abc']);
      await tester.enterText(find.byType(EditableText).first, 'Morning mix');
      await h.step(tester);
      await tester.tap(
        find.byWidgetPredicate((w) => w is Text && w.data == 'Morning mix'),
      );
      await h.step(tester);
      await tester.tap(find.text('First movement').last);
      await h.step(tester);
      expect(h.playback.started?.ids, ['abc', 'abc', 'def']);
      expect(h.playback.started?.index, 1);
      await tester.tap(find.bySemanticsLabel('Library').last);
      await h.step(tester);
      expect(find.byType(IosLibrarySources), findsOneWidget);
      expect(h.subscriptions, 1);
      await tester.tap(find.byTooltip('Import folder'));
      await h.step(tester);
      expect(h.calls.any((c) => c.method == 'importFolder'), isTrue);
      await tester.binding.setSurfaceSize(const Size(1194, 834));
      await h.step(tester);
      expect(find.text('Local files'), findsOneWidget);
      expect(find.text('2 tracks on this device'), findsOneWidget);
      await tester.tap(find.text('Albums'));
      await h.step(tester);
      await tester.tap(find.text('Various'));
      await h.step(tester);
      expect(find.text('Last movement'), findsOneWidget);
      expect(h.subscriptions, 1);
      await h.finish(tester);
    },
    variant: ios,
  );

  testWidgets(
    'Small iPhone, landscape and narrow iPad panes keep library actions reachable',
    (tester) async {
      final h = _Harness();
      await h.launch(tester);
      await tester.tap(find.bySemanticsLabel('Library').last);
      await h.step(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in const [
        Size(320, 568),
        Size(812, 375),
        Size(680, 1024),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await h.step(tester);
        expect(
          find.text('Import audio from Files').hitTestable(),
          findsOneWidget,
        );
        expect(find.byTooltip('Import folder').hitTestable(), findsOneWidget);
        expect(find.byType(IosLibrarySources), findsOneWidget);
      }
      expect(h.subscriptions, 1);
      await h.finish(tester);
    },
    variant: ios,
  );

  testWidgets(
    'Queue export confirms skipped sources and guards the revision and original members',
    (tester) async {
      final h = _Harness();
      await h.launch(tester);
      final l = AppLocalizationsEn();
      final save = chooseDevicePlaylist(
        tester.element(find.byType(IosHomeSections)),
        ['abc', 'ios-link:pc:1', 'abc', 'gone', 'def'],
        fromQueue: true,
        queueRevision: 31,
      );
      await h.step(tester);
      expect(find.text(l.queueLocalSelection(3, 2)), findsOneWidget);
      expect(h.calls.where((c) => c.method == 'replacePlaylist'), isEmpty);
      await tester.tap(find.text(l.addToPlaylist).last);
      await h.step(tester);
      await tester.tap(find.text('Morning mix').last);
      await h.step(tester);
      expect(await save, isTrue);
      expect(
        h.calls.singleWhere((c) => c.method == 'replacePlaylist').arguments,
        {
          'id': 'mix',
          'expectedName': 'Morning mix',
          'expectedIds': ['abc', 'gone', 'abc', 'def'],
          'trackIds': ['abc', 'gone', 'abc', 'def', 'abc', 'abc', 'def'],
          'queueRevision': 31,
        },
      );
      await h.finish(tester);
    },
    variant: ios,
  );

  testWidgets(
    'iPhone inbound URLs require consent before local playback or pairing',
    (tester) async {
      final h = _Harness();
      await h.launch(tester);
      h.incoming.success({'id': 'one', 'count': 1});
      await h.step(tester);
      expect(h.playback.started, isNull);
      await tester.tap(find.text('Cancel').last);
      await h.step(tester);
      expect(
        h.calls
            .lastWhere((c) => c.method == 'resolveDocuments')
            .arguments['accept'],
        isFalse,
      );
      h.incoming.success({'id': 'two', 'count': 1});
      await h.step(tester);
      await tester.tap(find.text('Play').last);
      await h.step(tester);
      expect(h.playback.started?.ids, ['def']);
      h.pairing.success(
        'echo://pair?host=192.168.1.4&port=26789&pairingId=demo&secret=never-show-this',
      );
      await h.step(tester);
      expect(find.textContaining('192.168.1.4:26789'), findsOneWidget);
      expect(find.textContaining('never-show-this'), findsNothing);
      await tester.tap(find.text('Cancel').last);
      await h.step(tester);
      expect(h.calls.where((c) => c.method == 'save'), isEmpty);
      await h.finish(tester);
    },
    variant: ios,
  );

  testWidgets('iOS radio and podcast use the shared native playback channel', (
    tester,
  ) async {
    final h = _Harness();
    await h.launch(tester);
    final library = BroadcastLibrary.device!;
    final station = (await library.stations()).single;
    expect(station.mediaId, 'radio:one');
    await library.playRadio(station);
    final feed = (await library.feeds()).single;
    final episode = (await library.episodes(feed.id)).episodes.single;
    expect(episode.position, const Duration(seconds: 1));
    await library.playEpisode(episode.id);
    expect(
      h.calls.singleWhere((c) => c.method == 'playRadio').arguments['id'],
      'one',
    );
    expect(h.calls.singleWhere((c) => c.method == 'playEpisode').arguments, {
      'id': 'podcast:show:1',
      'restart': false,
    });
    await h.finish(tester);
  }, variant: ios);

  testWidgets(
    'First-run music step offers Files and updates its imported count',
    (tester) async {
      final h = _Harness();
      await h.launch(tester, onboarding: true);
      final l = AppLocalizationsEn();
      await tester.tap(find.text(l.onboardingNext).first);
      await h.step(tester);
      expect(find.text(l.iosImportAudio).hitTestable(), findsOneWidget);
      await tester.tap(find.text(l.iosImportAudio).hitTestable());
      await h.step(tester);
      h.catalog.success(_catalog);
      await h.step(tester);
      expect(find.text(l.localTrackCount(2)), findsOneWidget);
      expect(h.subscriptions, 1);
      await h.finish(tester);
    },
    variant: ios,
  );
}
