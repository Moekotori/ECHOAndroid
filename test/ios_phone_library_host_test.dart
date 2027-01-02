import 'dart:convert';
import 'dart:io';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'iOS phone publication checks its bearer and serves indexed byte ranges',
    () async {
      final scratch = await Directory.systemTemp.createTemp(
        'echo-ios-share-test-',
      );
      addTearDown(() => scratch.delete(recursive: true));
      final audio = await File.fromUri(
        scratch.uri.resolve('sample.wav'),
      ).writeAsBytes([1, 2, 3, 4]);
      const bridge = MethodChannel('app.echo.platform/ios-audio-files');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var extras = 0;
      messenger.setMockMethodCallHandler(bridge, (call) async {
        if (call.method == 'lyrics') {
          expect(call.arguments, {'id': 'song-1'});
          return '[00:01.00]First line\r\n[00:02.50]Second line';
        }
        expect(call.method, 'publication');
        return {
          'favorites': ['song-1', 'missing'],
          'playlists': [
            {
              'id': 'mix',
              'name': 'Summer',
              'trackIds': ['song-1', 'missing', 'song-1'],
              'syncKey': 'private-key',
            },
          ],
          'tracks': [
            {
              'id': 'song-1',
              'title': 'A Song',
              'artist': 'Artist',
              'album': 'Album',
              'albumArtist': 'Various',
              'genre': 'Post-Rock',
              'hasArtwork': true,
              'durationMs': 5000,
              'filePath': audio.path,
            },
            for (var i = 1; i <= extras; i++)
              {
                'id': 'extra-$i',
                'title': 'Track $i',
                'artist': 'Guest',
                'album': 'Album',
                'albumArtist': 'Various',
                'durationMs': 5000 + i,
                'filePath': audio.path,
              },
          ],
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
      const library = MethodChannel('app.echo.platform/library');
      messenger.setMockMethodCallHandler(library, (call) async {
        expect(call.method, 'artwork');
        expect(call.arguments, {'id': 'song-1', 'size': 256});
        return Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(library, null));
      final pc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      pc.listen((request) => request.response.close());
      addTearDown(() => pc.close(force: true));

      final host = IosPhoneLibraryHost();
      final publication = await host.start(
        Uri(scheme: 'http', host: '127.0.0.1', port: pc.port),
        listenPort: 0,
      );
      addTearDown(() => host.stop(publication.sessionId));
      final client = _LoopbackHttpOverrides().createHttpClient(null);
      addTearDown(() => client.close(force: true));
      final trackUri = publication.baseUrl.resolve(
        '/echo-link/phone/v1/library/track?id=song-1',
      );
      final unsigned = await (await client.getUrl(trackUri)).close();
      expect(unsigned.statusCode, 401);
      await unsigned.drain<void>();

      Future<Map> metadata(Uri uri) async {
        final request = await client.getUrl(uri);
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${publication.token}',
        );
        final response = await request.close();
        expect(response.statusCode, 200);
        return jsonDecode(await response.transform(utf8.decoder).join()) as Map;
      }

      Future<Map> catalog(Map<String, String> query) async {
        final result = await metadata(
          trackUri.replace(
            path: '/echo-link/phone/v1/library/catalog',
            queryParameters: query,
          ),
        );
        return result['catalog'] as Map;
      }

      final artists = await catalog({'kind': 'artists'});
      final artist = (artists['entries'] as List).single as Map;
      expect(artist['id'], 'Artist');
      expect(artist['count'], 1);
      final albums = await catalog({
        'kind': 'albums',
        'parentKind': 'artist',
        'parentId': 'Artist',
      });
      final album = (albums['entries'] as List).single as Map;
      expect(album['title'], 'Album');
      expect(album['subtitle'], 'Various');
      expect(albums['parent'], {'kind': 'artist', 'id': 'Artist'});
      final songs = await catalog({
        'kind': 'songs',
        'parentKind': 'album',
        'parentId': album['id'] as String,
      });
      final listedSong = (songs['entries'] as List).single as Map;
      expect(listedSong['count'], 0);
      expect(listedSong['coverId'], 'song-1');
      expect(listedSong['genre'], 'Post-Rock');
      final genres = await catalog({'kind': 'genres'});
      final genre = (genres['entries'] as List).single as Map;
      expect(genre['kind'], 'genre');
      expect(genre['title'], 'Post-Rock');
      final byGenre = await catalog({
        'kind': 'songs',
        'parentKind': 'genre',
        'parentId': genre['id'] as String,
      });
      expect(((byGenre['entries'] as List).single as Map)['id'], 'song-1');
      final searched = await catalog({'kind': 'songs', 'q': 'post-rock'});
      expect(searched['total'], 1);
      final playlists = await catalog({'kind': 'playlists', 'q': 'summ'});
      final list = (playlists['entries'] as List).single as Map;
      expect(list['count'], 2);
      expect(list['coverId'], 'song-1');
      expect(jsonEncode(list), isNot(contains('private-key')));
      expect(jsonEncode(list), isNot(contains('filePath')));
      final members = await catalog({
        'kind': 'songs',
        'parentKind': 'playlist',
        'parentId': 'mix',
      });
      expect((members['entries'] as List).map((row) => row['id']), [
        'song-1',
        'song-1',
      ]);
      expect(members['supportsSorting'], isNull);
      expect(
        (await catalog({
          'kind': 'songs',
          'parentKind': 'playlist',
          'parentId': 'missing',
        }))['total'],
        0,
      );
      expect((await catalog({'kind': 'liked'}))['total'], 1);
      extras = 51;
      final ordered = await catalog({
        'kind': 'songs',
        'sort': 'durationDesc',
        'page': '2',
      });
      expect(ordered['supportsSorting'], true);
      expect(ordered['supportedSorts'], contains('durationDesc'));
      expect((ordered['entries'] as List).map((row) => row['id']), [
        'extra-1',
        'song-1',
      ]);
      expect((await catalog({'kind': 'albums'}))['total'], 1);
      extras = 0;
      final lyrics =
          (await metadata(
                trackUri.replace(path: '/echo-link/phone/v1/library/lyrics'),
              ))['lyrics']
              as Map;
      expect(lyrics['kind'], 'synced');
      expect(
        lyrics['syncedText'],
        '[00:01.00]First line\n[00:02.50]Second line',
      );
      final song = (await metadata(trackUri))['track'] as Map;
      expect(song['genre'], 'Post-Rock');
      expect(song.containsKey('filePath'), false);
      final cover = await (await client.getUrl(
        Uri.parse(song['artworkUrl'] as String),
      )).close();
      expect(cover.statusCode, 200);
      expect(cover.headers.contentType?.mimeType, 'image/jpeg');
      expect(await cover.expand((bytes) => bytes).toList(), [
        255,
        216,
        255,
        217,
      ]);
      final reading = await client.getUrl(
        Uri.parse(song['streamUrl'] as String),
      );
      reading.headers.set(HttpHeaders.rangeHeader, 'bytes=1-2');
      final audioResponse = await reading.close();
      expect(audioResponse.statusCode, 206);
      expect(
        audioResponse.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 1-2/4',
      );
      expect(await audioResponse.expand((bytes) => bytes).toList(), [2, 3]);
      final published = (await host.tracks(publication.sessionId, [
        'song-1',
      ])).single;
      expect(published.title, 'A Song');
      expect(published.hasArtwork, isTrue);
    },
  );

  test('phone lyrics payload separates synced and plain text', () {
    expect(phoneLyricsPayload(null), isNull);
    expect(phoneLyricsPayload('  '), isNull);
    expect(phoneLyricsPayload('[01:02.3]Hi'), {
      'kind': 'synced',
      'syncedText': '[01:02.3]Hi',
    });
    expect(phoneLyricsPayload('Just words\n[chorus]'), {
      'kind': 'plain',
      'plainText': 'Just words\n[chorus]',
    });
  });
}
