import 'dart:typed_data';

import 'package:echo_mobile/features/library/library_care.dart';
import 'package:echo_mobile/features/library/library_care_sources.dart';
import 'package:echo_mobile/features/library/playlist_subscription_sync.dart';
import 'package:echo_mobile/features/library/subscription_feeds.dart';
import 'package:echo_mobile/features/lyrics/automatic_lyrics.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('app.echo.platform/library');
const _track = LocalMusicTrack(
  id: 'one',
  title: 'Test',
  artist: 'Echo',
  duration: Duration(seconds: 30),
);
const _facts = {
  'lines': 0,
  'timed': 0,
  'words': 0,
  'revision': 'a',
  'edited': false,
  'protected': false,
  'artwork': false,
};
const _song = (
  id: '1',
  title: 'Test',
  artist: 'Echo',
  album: null,
  durationMs: 30000,
);
const _page = <FeedSong>[_song];

Map<String, Object> _preview({bool words = false}) => {
  'format': 'json',
  'synced': true,
  'offsetMs': 0,
  'metadata': <String, String>{},
  'lines': [
    for (int i = 0; i < 5; i++)
      {
        'startMs': 1000 * i,
        'text': 'A',
        'background': false,
        'alternateTexts': [],
        'words': [
          if (words)
            {'startMs': 1000 * i, 'endMs': 1000 * i + 500, 'text': 'A'},
        ],
      },
  ],
};

class _FixtureLibrary implements LocalMusicLibrary {
  @override
  Future<LocalLyricsPreview> previewLyrics(
    String text, {
    String? fileName,
  }) async => LocalLyricsPreview.fromMap(_preview(words: true));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  test('duplicate review excludes long versions and missing artist', () {
    CareTrack row(int i, int seconds, [String artist = 'Echo']) =>
        CareTrack.from(
          LocalMusicTrack(
            id: '$i',
            title: ' Test ',
            artist: artist,
            duration: Duration(seconds: seconds),
          ),
          _facts,
        );
    final groups = LibraryCare.duplicates([
      row(1, 30),
      row(2, 32),
      row(3, 35),
      row(4, 30, ''),
      row(5, 30, ''),
    ]);
    expect(groups.single.map((r) => r.track.id), ['1', '2']);
    expect(
      groups.first.first.issues,
      containsAll([CareIssue.cover, CareIssue.lyrics, CareIssue.tags]),
    );
  });
  test(
    'recording lookup checks duration and preserves populated values',
    () async {
      final sources = LibraryCareSources(
        get: (path, params) async => {
          'recordings': [
            for (final length in [30500, 95000])
              {
                'title': 'Test',
                'length': length,
                'score': 100,
                'artist-credit': [
                  {'name': 'Echo'},
                ],
                'releases': [
                  {
                    'id': '00112233-4455-6677-8899-aabbccddeeff',
                    'title': 'Album',
                    'status': 'Official',
                    'date': '2025-04-02',
                    'media': [
                      {
                        'position': 1,
                        'track': [
                          {'number': '2'},
                        ],
                      },
                    ],
                  },
                ],
              },
          ],
        },
      );
      addTearDown(sources.dispose);
      final releases = await sources.search(_track, cover: true, tags: true);
      expect(releases.single.exact, true);
      expect(releases.single.patch, {
        'album': 'Album',
        'year': 2025,
        'trackNumber': 2,
        'discNumber': 1,
      });
    },
  );
  test(
    'batch only writes trusted lyrics at explicit save, skips personal corrections',
    () async {
      int saved = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        switch (call.method) {
          case 'inspectLibraryTrack':
            return {
              ..._facts,
              'lines': 5,
              'preview': _preview(),
              'lyricsRevision': 'track-lyrics',
            };
          case 'compareLyricTimings':
            return [
              {
                'lines': [
                  for (int i = 0; i < 5; i++)
                    {
                      'index': i,
                      'ends': Int32List.fromList([1]),
                      'startsMs': Int32List.fromList([i * 1000]),
                      'endsMs': Int32List.fromList([i * 1000 + 500]),
                    },
                ],
              },
            ];
          case 'applyLibraryCare':
            expect(call.arguments['revision'], 'track-lyrics');
            expect(call.arguments['patch']['aligned'], true);
            saved++;
            return true;
        }
        fail('unexpected ${call.method}');
      });
      final work = LibraryCare(null, null);
      addTearDown(work.dispose);
      work.rows.addAll([
        for (final personal in [true, false])
          CareTrack.from(_track, {
            ..._facts,
            'lines': 5,
            'timed': 5,
            'protected': personal,
          }),
      ]);
      await work.prepare(const CareOptions(fill: true));
      expect(saved, 0);
      expect(work.reviews.map((r) => r.result), [
        CareResult.skipped,
        CareResult.ready,
      ]);
      final choice = work.reviews.last;
      await work.save({choice: choice.choices.single});
      expect(saved, 1);
      expect(choice.result, CareResult.saved);
    },
  );
  test(
    'unstable pages, truncated output, network loss and cancellation never authorize removal',
    () async {
      FeedPage page({
        int? next,
        String? rev,
        int total = 1,
        bool short = false,
      }) => (
        songs: _page,
        next: next,
        total: total,
        revision: rev,
        truncated: short,
      );
      Future<SubscriptionSnapshot> read(Future<FeedPage> Function(int) fn) =>
          SubscriptionSnapshot.read(fn, () => true);
      expect((await read((_) async => page())).complete, isTrue);
      expect((await read((_) async => page(short: true))).complete, isFalse);
      final legacyPC = await read(
        (n) async =>
            n == 0 ? page(short: true, total: 2, next: 1) : page(total: 2),
      );
      expect(legacyPC.songs, hasLength(2));
      expect(legacyPC.complete, false);
      final stale = await read(
        (n) async => n == 0
            ? page(rev: '1', total: 2, next: 1)
            : page(rev: '2', total: 2),
      );
      expect(stale.complete, false);
      final partial = await read(
        (n) async =>
            n == 0 ? page(total: 2, next: 1) : throw const FormatException(),
      );
      expect(partial.complete, false);
      expect(partial.songs.length, 1);
      var live = true;
      final cancelled = await SubscriptionSnapshot.read((_) async {
        live = false;
        return page();
      }, () => live);
      expect(cancelled.songs, isEmpty);
      int reads = 0;
      final changed = await SubscriptionSnapshot.read(
        (_) async => page(total: ++reads),
        () => true,
        verify: true,
      );
      expect(changed.complete, false);
    },
  );
  testWidgets(
    'playback overlay is opt-in, refreshes once and respects personal offsets',
    (t) async {
      const track = Track(
        id: 'one',
        title: 'Test',
        artist: 'Echo',
        album: 'Album',
        duration: Duration(seconds: 30),
        quality: AudioQuality.lossless('FLAC'),
        cover: CoverArt(1),
        indexKey: 'T',
      );
      final settings = SettingsController();
      final player = PlayerController()..play(track);
      var runs = 0, offset = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        switch (call.method) {
          case 'lyricsSelection':
          case 'lyricsCalibration':
            return null;
          case 'echoLinkLocalSync':
            return '{"offsetMs":$offset}';
          case 'lyricAlignmentStatus':
            return 'ready';
          case 'compareLyricTimings':
            runs++;
            return [
              {
                'lines': [
                  for (int i = 0; i < 5; i++)
                    {
                      'index': i,
                      'ends': Int32List.fromList([1]),
                      'startsMs': Int32List.fromList([i * 1000]),
                      'endsMs': Int32List.fromList([i * 1000 + 500]),
                    },
                ],
              },
            ];
        }
        fail('unexpected ${call.method}');
      });
      final service = AutomaticLyrics(
        player,
        settings,
        _FixtureLibrary(),
        (_) async => [
          for (int i = 0; i < 5; i++) LyricLine(Duration(seconds: i), 'A'),
        ],
      )..start();
      try {
        await t.pump(const Duration(seconds: 1));
        expect(runs, 0);
        settings.set('aiLyricsTiming', true);
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(service.forTrack(track)?.first.hasWords, true);
        await t.pump(const Duration(seconds: 1));
        expect(runs, 1);
        expect(player.lyricsRevision, 1);
        offset = 100;
        player.refreshLyrics(track.id);
        await t.pump(const Duration(seconds: 1));
        expect(runs, 1);
        expect(service.forTrack(track), isNull);
      } finally {
        service.dispose();
        player.dispose();
        settings.dispose();
      }
    },
  );
}
