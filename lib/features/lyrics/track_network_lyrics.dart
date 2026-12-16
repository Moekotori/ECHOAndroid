import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:http/http.dart' as http;

import '../library/track.dart';
import 'device_lyrics.dart';
import 'formats/lyrics_parser.dart';
import 'lyric_line.dart';

/// Looks up lyrics for songs outside the Android Room library by metadata.
class TrackNetworkLyrics {
  TrackNetworkLyrics({required this.android, http.Client Function()? client})
    : _client = client ?? http.Client.new;

  final bool android;
  final http.Client Function() _client;
  static const _timeout = Duration(seconds: 5);
  static const _maximumBytes = 1500000;
  final _pending =
      <(String, String, String, Duration), Future<List<LyricLine>>>{};
  final _ready = <(String, String, String, Duration), List<LyricLine>>{};

  Future<List<LyricLine>> load(Track track) async {
    final key = (
      track.title.trim(),
      track.artist.trim(),
      track.album.trim(),
      track.duration,
    );
    if (key.$1.isEmpty || key.$2.isEmpty) return const [];
    final cached = _ready.remove(key);
    if (cached != null) return _ready[key] = cached;
    final pending = _pending[key];
    if (pending != null) return pending;

    final request = _fetch(key);
    _pending[key] = request;
    try {
      final lines = await request;
      if (lines.isNotEmpty) {
        _ready[key] = lines;
        if (_ready.length > 8) _ready.remove(_ready.keys.first);
      }
      return lines;
    } finally {
      _pending.remove(key);
    }
  }

  Future<List<LyricLine>> _fetch(
    (String, String, String, Duration) query,
  ) async {
    final (title, artist, album, duration) = query;
    try {
      if (android) {
        final preview = await const LocalLibraryFiles().onlineLyricsForMetadata(
          title: title,
          artist: artist,
          album: album,
          duration: duration,
        );
        return DeviceLyrics.displayLines(preview);
      }
      return await _lrclib(title, artist, album, duration);
    } on Exception {
      // Playback can continue and the next request can try again.
      return const [];
    }
  }

  Future<List<LyricLine>> _lrclib(
    String title,
    String artist,
    String album,
    Duration duration,
  ) async {
    final client = _client();
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {
        'track_name': title,
        'artist_name': artist,
      });
      final request = http.Request('GET', uri)
        ..headers['User-Agent'] = 'ECHO Mobile';
      final response = await client.send(request).timeout(_timeout);
      if (response.statusCode != 200) return const [];
      final bytes = await _readBody(response).timeout(_timeout);
      final body = jsonDecode(utf8.decode(bytes));
      if (body is! List) return const [];
      final matches = <({Map song, int delta, int albumRank})>[];
      final expectedAlbum = _name(album);
      for (final song in body.take(100).whereType<Map>()) {
        if (_name(song['trackName'] ?? song['name']) != _name(title) ||
            _name(song['artistName']) != _name(artist)) {
          continue;
        }
        final songDuration = song['duration'];
        final candidateAlbum = _name(song['albumName']);
        final albumRank = expectedAlbum.isEmpty || candidateAlbum.isEmpty
            ? 1
            : candidateAlbum == expectedAlbum
            ? 0
            : 2;
        final int delta;
        if (duration > Duration.zero &&
            songDuration is num &&
            songDuration.isFinite &&
            songDuration > 0) {
          final difference = (songDuration - duration.inMilliseconds / 1000)
              .abs();
          if (difference > (albumRank == 2 ? 3 : 8)) continue;
          delta = (difference * 1000).round();
        } else {
          if (albumRank != 0) continue;
          delta = 8000;
        }
        matches.add((song: song, delta: delta, albumRank: albumRank));
      }
      matches.sort((left, right) => left.delta.compareTo(right.delta));
      for (final rank in [0, 1, 2]) {
        final candidates = matches.where((match) => match.albumRank == rank);
        for (final field in ['syncedLyrics', 'plainLyrics']) {
          for (final match in candidates) {
            final text = match.song[field];
            if (text is! String || text.trim().isEmpty) continue;
            try {
              final synced = field == 'syncedLyrics';
              final parsed = synced
                  ? LyricsParser.parse(text)
                  : LyricsParser.parsePlain(text);
              if (synced && !parsed.synced) continue;
              if (parsed.lines.any((line) => line.text.trim().isNotEmpty)) {
                return parsed.lines;
              }
            } on LyricsFormatException {
              continue;
            }
          }
        }
      }
      return const [];
    } finally {
      client.close();
    }
  }

  static Future<List<int>> _readBody(http.StreamedResponse response) async {
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _maximumBytes) {
        throw const FormatException('Lyrics response exceeds limit');
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  static String _name(Object? text) => switch (text) {
    final String name => name.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    ),
    _ => '',
  };
}
