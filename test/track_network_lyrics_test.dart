import 'dart:convert';

import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/track_network_lyrics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _song = Track(
  id: 'cloud:sample',
  title: 'Sample',
  artist: 'Artist',
  album: 'Album',
  duration: Duration(minutes: 3),
  quality: AudioQuality.lossless('FLAC'),
  cover: CoverArt(1),
  indexKey: 'S',
);

Map<String, Object?> record({
  String artist = 'Artist',
  String album = 'Album',
  int duration = 180,
  String? synced,
  String? plain,
}) => {
  'trackName': 'Sample',
  'artistName': artist,
  'albumName': album,
  'duration': duration,
  'syncedLyrics': synced,
  'plainLyrics': plain,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'iOS lookup retries a failure and caches a verified timed match',
    () async {
      var requests = 0;
      final source = TrackNetworkLyrics(
        android: false,
        client: () => MockClient((request) async {
          requests++;
          expect(request.url.queryParameters, {
            'track_name': 'Sample',
            'artist_name': 'Artist',
          });
          if (requests == 1) return http.Response('', 503);
          return http.Response(
            jsonEncode([
              record(artist: 'Someone else', synced: '[00:01.00]wrong artist'),
              record(duration: 210, synced: '[00:01.00]wrong version'),
              record(album: 'Live', duration: 185, synced: '[00:01.00]live'),
              record(plain: 'plain'),
              record(duration: 181, synced: '[00:02.00]matched'),
            ]),
            200,
          );
        }),
      );
      expect(await source.load(_song), isEmpty);
      final lines = await source.load(_song);
      expect(lines.single.text, 'matched');
      expect(lines.single.at, const Duration(seconds: 2));
      expect(await source.load(_song), same(lines));
      expect(requests, 2);
    },
  );

  test('Android streams query by metadata without a Room track ID', () async {
    const channel = MethodChannel('app.echo.platform/library');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'onlineLyricsForMetadata');
      expect(call.arguments, {
        'title': 'Sample',
        'artist': 'Artist',
        'album': 'Album',
        'durationMs': 180000,
      });
      return {
        'format': 'lrc',
        'synced': true,
        'offsetMs': 0,
        'metadata': <String, String>{},
        'lines': [
          {
            'startMs': 1000,
            'text': 'from Android',
            'background': false,
            'words': <Object>[],
            'alternateTexts': <Object>[],
          },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final lines = await TrackNetworkLyrics(android: true).load(_song);
    expect(lines.single.text, 'from Android');
  });

  test(
    'iOS prefers the matching album over a timed same-length different version',
    () async {
      final source = TrackNetworkLyrics(
        android: false,
        client: () => MockClient(
          (_) async => http.Response(
            jsonEncode([
              record(album: 'Live', synced: '[00:01.00]wrong live version'),
              record(album: '', synced: '[00:01.00]unknown album'),
              record(duration: 183, plain: '[00:45] literal lyric'),
            ]),
            200,
          ),
        ),
      );
      final lines = await source.load(_song);
      expect(lines.single.text, '[00:45] literal lyric');
      expect(lines.single.at.isNegative, isTrue);
    },
  );
}
