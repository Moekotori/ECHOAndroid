import 'dart:async';
import 'dart:typed_data';

import 'package:echo_platform/echo_platform.dart';
import 'package:http/http.dart' as http;

import '../artist_info/artist_info_client.dart';
import '../tag_editor/musicbrainz_release.dart';

bool missingTag(String? value) =>
    value == null ||
    value.trim().isEmpty ||
    value.trim().toLowerCase() == '<unknown>';
String catalogKey(String? s) =>
    (s ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class CareRelease {
  const CareRelease(
    this.id,
    this.album,
    this.artist,
    this.year,
    this.patch,
    this.exact, {
    required this.cover,
  });
  final String id, album, artist;
  final int? year;
  final Map<String, Object> patch;
  final bool exact, cover;
  String get description =>
      [album, artist, if (year != null) '$year'].join(' · ');
}

/// MusicBrainz recording search shares the application's global request queue.
/// Artwork goes through the Cover Art Archive using only the release UUID.
class LibraryCareSources {
  LibraryCareSources({MusicBrainzJson? get, http.Client? client})
    : _get = get ?? ArtistInfoClient.instance.musicBrainz,
      _client = client ?? http.Client();
  final MusicBrainzJson _get;
  final http.Client _client;
  static final _id = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
  final _covers = <String, Uint8List?>{};
  void dispose() {
    _client.close();
    _covers.clear();
  }

  Future<List<CareRelease>> search(
    LocalMusicTrack t, {
    required bool cover,
    required bool tags,
  }) async {
    if (missingTag(t.title)) return [];
    String term(String value) =>
        '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
    final reply = await _get('recording/', {
      'query': [
        'recording:${term(t.title)}',
        if (!missingTag(t.artist)) 'artist:${term(t.artist)}',
        if (!missingTag(t.album)) 'release:${term(t.album!)}',
      ].join(' AND '),
      'limit': '8',
    });
    final results = <String, CareRelease>{};
    Iterable<Map> maps(Object? list) =>
        list is List ? list.whereType<Map>() : const [];
    String credit(Map row) => maps(row['artist-credit'])
        .map(
          (a) =>
              '${a['name'] ?? (a['artist'] as Map?)?['name'] ?? ''}${a['joinphrase'] ?? ''}',
        )
        .join()
        .trim();
    int? integer(Object? n) => int.tryParse(n?.toString() ?? '');
    for (final recording in maps(reply['recordings'])) {
      final artist = credit(recording);
      final ms = integer(recording['length']);
      final delta = ms == null || t.duration.inMilliseconds <= 0
          ? null
          : (t.duration.inMilliseconds - ms).abs();
      if (delta != null && delta > 10000) continue;
      final sameTitle =
          catalogKey(recording['title'] as String?) == catalogKey(t.title);
      final sameArtist =
          catalogKey(artist) == catalogKey(t.artist) && !missingTag(artist);
      for (final release in maps(recording['releases'])) {
        final id = release['id']?.toString() ?? '';
        final album = release['title']?.toString() ?? '';
        if (!_id.hasMatch(id) || missingTag(album)) continue;
        final albumMatches =
            missingTag(t.album) || catalogKey(album) == catalogKey(t.album);
        if (!albumMatches || !sameTitle && !sameArtist) continue;
        final albumArtist = credit(release);
        final year = integer(release['date']?.toString().split('-').first);
        final media = maps(release['media']).firstOrNull;
        final part = maps(media?['track'] ?? media?['tracks']).firstOrNull;
        final position = integer(part?['number'] ?? part?['position']);
        final disc = integer(media?['position']);
        final genres = maps(
          recording['tags'],
        ).where((e) => (integer(e['count']) ?? 0) >= 2);
        final genre = genres.firstOrNull?['name']?.toString();
        final patch = <String, Object>{
          if (tags) ...{
            if (missingTag(t.artist) && !missingTag(artist)) 'artist': artist,
            if (missingTag(t.album)) 'album': album,
            if (missingTag(t.albumArtist) && !missingTag(albumArtist))
              'albumArtist': albumArtist,
            if (t.year == null && year != null && year >= 1000) 'year': year,
            if (t.trackNumber == null && position != null && position > 0)
              'trackNumber': position,
            if (t.discNumber == null && disc != null && disc > 0)
              'discNumber': disc,
            if (missingTag(t.genre) && !missingTag(genre)) 'genre': genre!,
          },
        };
        if (patch.isEmpty && !cover) continue;
        final exact =
            sameTitle &&
            sameArtist &&
            delta != null &&
            delta <= 2000 &&
            (integer(recording['score']) ?? 0) >= 95 &&
            release['status'] == 'Official' &&
            !patch.containsKey('genre') &&
            (t.year == null || t.year == year) &&
            (t.trackNumber == null || position == t.trackNumber) &&
            (t.discNumber == null || disc == t.discNumber);
        if (results[id]?.exact != true) {
          results[id] = CareRelease(
            id,
            album,
            artist,
            year,
            patch,
            exact,
            cover: cover,
          );
        }
      }
    }
    final rows = results.values.toList()
      ..sort((a, b) => (b.exact ? 1 : 0) - (a.exact ? 1 : 0));
    return rows.take(6).toList();
  }

  Future<Uint8List?> cover(String id) async {
    if (!_id.hasMatch(id)) throw const FormatException('release');
    if (_covers.containsKey(id)) return _covers[id];
    final uri = Uri.https('coverartarchive.org', '/release/$id/front-500');
    final r = await _client
        .send(http.Request('GET', uri)..maxRedirects = 5)
        .timeout(const Duration(seconds: 12));
    if (r.statusCode != 200 ||
        (r.contentLength ?? 0) > 4194304 ||
        r.headers['content-type']?.startsWith('image/') != true) {
      await r.stream.listen(null).cancel();
      if (r.statusCode != 404) throw const FormatException('cover');
      return _remember(id, null);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in r.stream.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 4194304) {
        throw const FormatException('cover');
      }
      bytes.add(chunk);
    }
    return _remember(id, bytes.takeBytes());
  }

  Uint8List? _remember(String key, Uint8List? bytes) {
    if (_covers.length >= 6) _covers.remove(_covers.keys.first);
    return _covers[key] = bytes;
  }
}
