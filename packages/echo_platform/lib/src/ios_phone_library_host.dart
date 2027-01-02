import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'local_collections.dart';

/// Foreground opt-in Echo Link publication. Only indexed iOS app files are served.
class IosPhoneLibraryHost implements PhoneLibraryHost {
  IosPhoneLibraryHost({this.lyricsForTrack});

  /// Set by the app to share the same parsed, clipped lines as the iOS player.
  final Future<Map<String, Object?>?> Function(String id)? lyricsForTrack;

  static const _channel = MethodChannel('app.echo.platform/ios-audio-files');
  static const _lease = Duration(minutes: 3);
  static final _random = math.Random.secure();
  _IosShare? _share;

  static String _token() => base64Url
      .encode(List<int>.generate(24, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  @override
  Future<PhoneLibraryPublication> start(
    Uri peer, {
    required int listenPort,
  }) async {
    if (_share != null) {
      throw StateError('An iOS publication is already active');
    }
    final socket = await Socket.connect(
      peer.host,
      peer.port,
      timeout: const Duration(seconds: 5),
    );
    final address = socket.address;
    socket.destroy();
    if (address.type != InternetAddressType.IPv4) {
      throw StateError('Echo Link needs an IPv4 route');
    }
    final server = await HttpServer.bind(address, listenPort);
    if (_share != null) {
      await server.close(force: true);
      throw StateError('An iOS publication is already active');
    }
    final publication = PhoneLibraryPublication(
      _token(),
      Uri(scheme: 'http', host: address.address, port: server.port),
      _token(),
    );
    final share = _share = _IosShare(server, publication);
    await renew(publication.sessionId);
    server.listen(
      (request) => unawaited(_handle(share, request)),
      onError: (Object _) => unawaited(stop(publication.sessionId)),
    );
    return publication;
  }

  @override
  Future<void> renew(String sessionId) async {
    final share = _share;
    if (share == null || share.value.sessionId != sessionId) {
      throw StateError('Publication expired');
    }
    share.timer?.cancel();
    share.timer = Timer(_lease, () => unawaited(stop(sessionId)));
  }

  @override
  Future<void> stop(String sessionId) async {
    final share = _share;
    if (share == null || share.value.sessionId != sessionId) return;
    _share = null;
    share.timer?.cancel();
    await share.server.close(force: true);
  }

  Future<Map> _catalog() async =>
      await _channel.invokeMapMethod('publication') ?? const {};

  Map<String, Map> _rows(Map data) => {
    for (final row in (data['tracks'] as List? ?? const []).cast<Map>())
      row['id'] as String: row,
  };

  String _opaque(String value) =>
      base64Url.encode(utf8.encode(value)).replaceAll('=', '');

  String _albumArtist(Map row) {
    final artist = (row['albumArtist'] as String?)?.trim() ?? '';
    return artist.isNotEmpty ? artist : row['artist'] as String;
  }

  String _albumId(Map row) =>
      _opaque(jsonEncode([_albumArtist(row), row['album']]));

  static String _genre(Map row) => (row['genre'] as String? ?? '').trim();

  /// 同一流派不分大小写归为一组，与 Android 的 genreKey 一致。
  String? _genreId(Map row) {
    final genre = _genre(row);
    return genre.isEmpty ? null : _opaque(genre.toLowerCase());
  }

  static const _trackOrders = {
    'titleAsc': 'title',
    'titleDesc': 'title',
    'artist': 'artist',
    'artistDesc': 'artist',
    'album': 'album',
    'albumDesc': 'album',
    'durationAsc': 'durationMs',
    'durationDesc': 'durationMs',
  };

  Iterable<Map<String, Object?>> _entries(
    Map data,
    Map<String, Map> index,
    Map<String, String> params,
    bool Function(Map) matches,
  ) {
    final parent = params['parentId'];
    final kind = params['kind'] ?? 'songs';
    final playlists = (data['playlists'] as List? ?? const []).whereType<Map>();
    Iterable<Map> members(Map playlist) sync* {
      for (final id in (playlist['trackIds'] as List? ?? const [])) {
        if (index[id] case final row?) yield row;
      }
    }

    if (kind == 'playlists' && parent == null && params['parentKind'] == null) {
      final search = (params['q'] ?? '').toLowerCase();
      return playlists
          .where((p) => (p['name'] as String).toLowerCase().contains(search))
          .map((p) {
            var count = 0;
            String? cover;
            for (final row in members(p)) {
              count++;
              if (row['hasArtwork'] == true) cover ??= row['id'] as String;
            }
            return <String, Object?>{
              'kind': 'playlist',
              'id': p['id'],
              'title': p['name'],
              'subtitle': '',
              'count': count,
              'coverId': ?cover,
            };
          });
    }
    Iterable<Map> tracks = index.values;
    if (kind == 'liked') {
      if (parent != null || params['parentKind'] != null) return const [];
      final favorites = (data['favorites'] as List? ?? const []).toSet();
      tracks = tracks.where((row) => favorites.contains(row['id']));
    }
    if (params['parentKind'] == 'playlist') {
      final list = playlists.where((p) => p['id'] == parent).firstOrNull;
      if (kind != 'songs' || list == null || parent == null) return const [];
      tracks = members(list);
    }
    final inScope = tracks.where(
      (row) => switch (params['parentKind']) {
        null => parent == null,
        'artist' => row['artist'] == parent,
        'album' => _albumId(row) == parent,
        'genre' => _genreId(row) == parent,
        'playlist' => true,
        _ => false,
      },
    );
    if (kind == 'songs' || kind == 'liked') {
      Iterable<Map> rows = inScope.where(matches);
      // Sort the complete matching reference list before slicing. Never
      // replace playlist order or the order of a multi-track album.
      final order = params['sort'];
      final key = _trackOrders[order];
      if (key != null && parent == null) {
        final direction = order!.endsWith('Desc') ? -1 : 1;
        rows = rows.toList()
          ..sort((a, b) {
            final result = key == 'durationMs'
                ? (a[key] as int).compareTo(b[key] as int)
                : (a[key] as String).toLowerCase().compareTo(
                    (b[key] as String).toLowerCase(),
                  );
            return result != 0
                ? direction * result
                : (a['id'] as String).compareTo(b['id'] as String);
          });
      }
      return rows.map(
        (row) => {
          'id': row['id'],
          'title': row['title'],
          'subtitle': row['artist'],
          'kind': 'track',
          'count': 0,
          'artist': row['artist'],
          'album': row['album'],
          'albumArtist': _albumArtist(row),
          if ((row['album'] as String).isNotEmpty) 'albumId': _albumId(row),
          'durationMs': row['durationMs'],
          if (_genre(row) case final genre when genre.isNotEmpty)
            'genre': genre,
          'canPlay': true,
          if (row['hasArtwork'] == true) 'coverId': row['id'],
        },
      );
    }
    final (
      String entryKind,
      String? Function(Map) groupId,
      String Function(Map) title,
    ) = switch (kind) {
      'albums' => (
        'album',
        (row) => (row['album'] as String).isEmpty ? null : _albumId(row),
        (row) => row['album'] as String,
      ),
      'artists' => (
        'artist',
        (row) =>
            (row['artist'] as String).isEmpty ? null : row['artist'] as String,
        (row) => row['artist'] as String,
      ),
      'genres' => ('genre', _genreId, _genre),
      _ => ('', (_) => null, (_) => ''),
    };
    if (entryKind.isEmpty) return const [];
    final groups = <String, List<Map>>{};
    for (final row in inScope) {
      final id = groupId(row);
      if (id != null) (groups[id] ??= []).add(row);
    }
    return [
      for (final group in groups.entries)
        if (group.value.any(matches))
          {
            'id': group.key,
            'kind': entryKind,
            'title': title(group.value.first),
            'subtitle': entryKind == 'album'
                ? _albumArtist(group.value.first)
                : '',
            'count': group.value.length,
            'coverId': group.value
                .where((row) => row['hasArtwork'] == true)
                .firstOrNull?['id'],
          },
    ];
  }

  /// 文件内嵌的歌词原文；没有或读取失败时为 null。
  Future<String?> _lyrics(String id) async {
    try {
      return await _channel.invokeMethod<String>('lyrics', {'id': id});
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<List<PhoneLibraryTrack>> tracks(
    String sessionId,
    List<String> trackIds,
  ) async {
    final share = _share;
    if (share == null || share.value.sessionId != sessionId) {
      throw StateError('Publication expired');
    }
    final rows = _rows(await _catalog());
    if (!identical(_share, share)) throw StateError('Publication expired');
    return [
      for (final id in trackIds)
        if (rows[id] case final row?)
          PhoneLibraryTrack(
            id: id,
            title: row['title'] as String,
            artist: row['artist'] as String,
            album: row['album'] as String,
            hasArtwork: row['hasArtwork'] == true,
            durationMs: row['durationMs'] as int,
          ),
    ];
  }

  bool _equals(String? actual, String expected) {
    if (actual == null || actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> _handle(_IosShare share, HttpRequest request) async {
    final result = request.response;
    if (share.active >= 6) {
      result.statusCode = 503;
      await result.close();
      return;
    }
    share.active++;
    try {
      if (!const {'GET', 'HEAD'}.contains(request.method) ||
          request.headers.value('origin') != null ||
          request.headers.value('cookie') != null) {
        result.statusCode = 403;
        return;
      }
      final token = share.value.token;
      final path = request.uri.pathSegments;
      if (path.length == 4 &&
          path[0] == 'echo-link' &&
          const {'phone-stream', 'phone-art'}.contains(path[1])) {
        if (!_equals(path[2], token) ||
            request.uri.hasQuery ||
            path[3].length > 1400 ||
            !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(path[3])) {
          result.statusCode = 401;
          return;
        }
        final String id;
        try {
          id = utf8.decode(base64Url.decode(base64Url.normalize(path[3])));
        } on FormatException {
          result.statusCode = 404;
          return;
        }
        final row = _rows(await _catalog())[id];
        if (row == null) {
          result.statusCode = 404;
        } else if (path[1] == 'phone-stream') {
          await _audio(request, File(row['filePath'] as String));
        } else {
          final data = row['hasArtwork'] == true
              ? await const LocalCollections().artwork(id, 256)
              : null;
          if (data == null || data.isEmpty) {
            result.statusCode = 404;
          } else {
            result.headers.contentType = ContentType('image', 'jpeg');
            result.contentLength = data.length;
            if (request.method == 'GET') result.add(data);
          }
        }
        return;
      }
      if (!_equals(request.headers.value('authorization'), 'Bearer $token')) {
        result.statusCode = 401;
        return;
      }
      final params = request.uri.queryParameters;
      final data = await _catalog();
      if (!identical(_share, share)) {
        result.statusCode = 410;
        return;
      }
      final index = _rows(data);
      final page = (int.tryParse(params['page'] ?? '') ?? 1).clamp(1, 100000);
      final query = (params['q'] ?? '').trim().toLowerCase();
      if (query.runes.length > 256 ||
          (params['parentKind'] == null) != (params['parentId'] == null)) {
        result.statusCode = 400;
        return;
      }
      bool matches(Map row) => [
        'title',
        'artist',
        'album',
        'albumArtist',
        'genre',
      ].any((key) => (row[key] as String? ?? '').toLowerCase().contains(query));
      Map<String, Object?> track(Map row) {
        final opaque = _opaque(row['id'] as String);
        return {
          'id': row['id'],
          'title': row['title'],
          'artist': row['artist'],
          'album': row['album'],
          'albumArtist': _albumArtist(row),
          'durationMs': row['durationMs'],
          if (_genre(row) case final genre when genre.isNotEmpty)
            'genre': genre,
          'streamUrl': share.value.baseUrl
              .resolve('/echo-link/phone-stream/$token/$opaque')
              .toString(),
          if (row['hasArtwork'] == true)
            'artworkUrl': share.value.baseUrl
                .resolve('/echo-link/phone-art/$token/$opaque')
                .toString(),
        };
      }

      Object body;
      switch (request.uri.path) {
        case '/echo-link/phone/v1/library/catalog':
          final available = _entries(data, index, params, matches);
          final sortable =
              params['parentKind'] == null &&
              const {'songs', 'liked'}.contains(params['kind'] ?? 'songs');
          final entries = <Map<String, Object?>>[];
          final offset = (page - 1) * 50;
          var total = 0;
          for (final row in available) {
            if (total >= offset && entries.length < 50) entries.add(row);
            total++;
          }
          body = {
            'catalog': {
              'entries': entries,
              'total': total,
              'pageSize': 50,
              'page': page,
              'supportsScopedSearch': true,
              if (sortable) ...{
                'supportsSorting': true,
                'supportedSorts': _trackOrders.keys.toList(),
              },
              if (params['parentKind'] != null)
                'parent': {
                  'kind': params['parentKind'],
                  'id': params['parentId'],
                },
            },
          };
        case '/echo-link/phone/v1/library/tracks':
          final rows = index.values.where(matches).toList();
          final size = (int.tryParse(params['pageSize'] ?? '') ?? 50).clamp(
            1,
            100,
          );
          body = {
            'version': 1,
            'tracks': rows
                .skip((page - 1) * size)
                .take(size)
                .map(track)
                .toList(),
            'totalCount': rows.length,
          };
        case '/echo-link/phone/v1/library/track':
          final item = index[params['id']];
          if (item == null) {
            result.statusCode = 404;
            return;
          }
          body = {'track': track(item)};
        case '/echo-link/phone/v1/library/lyrics':
          final id = params['id'];
          if (id == null || !index.containsKey(id)) {
            result.statusCode = 404;
            return;
          }
          final provider = lyricsForTrack;
          body = {
            'lyrics': provider == null
                ? phoneLyricsPayload(await _lyrics(id))
                : await provider(id),
          };
        default:
          result.statusCode = 404;
          return;
      }
      result.headers.contentType = ContentType.json;
      if (request.method == 'GET') result.write(jsonEncode(body));
    } on Exception {
      try {
        result.statusCode = 500;
      } on StateError {
        /* A binary response may already be streaming. */
      }
    } finally {
      share.active--;
      try {
        await result.close();
      } on IOException {
        // The peer may disconnect while streaming.
      }
    }
  }

  Future<void> _audio(HttpRequest request, File file) async {
    final size = await file.length();
    final range = request.headers.value(HttpHeaders.rangeHeader);
    var start = 0;
    var end = size;
    if (range != null) {
      final match = RegExp(r'^bytes=([0-9]*)-([0-9]*)$').firstMatch(range);
      final lo = int.tryParse(match?.group(1) ?? '');
      final hi = int.tryParse(match?.group(2) ?? '');
      if (match == null ||
          size == 0 ||
          lo == null && (hi == null || hi == 0) ||
          lo != null && (lo >= size || hi != null && hi < lo)) {
        request.response.statusCode = 416;
        request.response.headers.set('content-range', 'bytes */$size');
        return;
      }
      if (lo == null) {
        start = math.max(0, size - hi!);
      } else {
        start = lo;
        if (hi != null && hi < size - 1) end = hi + 1;
      }
      request.response.statusCode = 206;
      final last = end - 1;
      request.response.headers.set('content-range', 'bytes $start-$last/$size');
    }
    request.response.headers.set('accept-ranges', 'bytes');
    request.response.headers.contentType = ContentType.binary;
    request.response.contentLength = end - start;
    if (request.method == 'GET') {
      await request.response.addStream(file.openRead(start, end));
    }
  }
}

/// GPUI 读取 `syncedText`，没有时退回 `plainText`。带 LRC 时间戳的按同步歌词发送；
/// 空文本或超过 512 KiB 时不提供歌词。
@visibleForTesting
Map<String, Object?>? phoneLyricsPayload(String? raw) {
  final text = raw?.replaceAll('\r\n', '\n').trim() ?? '';
  if (text.isEmpty || utf8.encode(text).length > 512 * 1024) return null;
  final synced = RegExp(
    r'^\s*\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]',
    multiLine: true,
  ).hasMatch(text);
  return synced
      ? {'kind': 'synced', 'syncedText': text}
      : {'kind': 'plain', 'plainText': text};
}

class _IosShare {
  _IosShare(this.server, this.value);
  final HttpServer server;
  final PhoneLibraryPublication value;
  Timer? timer;
  int active = 0;
}
