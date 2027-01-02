import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'transport.dart';

enum LinkCatalogKind {
  songs,
  albums,
  artists,
  bands,
  folders,
  genres,
  playlists,
  liked,
  likedAlbums,
}

enum LinkCatalogParent { album, artist, folder, genre, playlist }

enum LinkFacet {
  year('Year'),
  decade('Decade'),
  genre('Genre'),
  playlist('Playlist'),
  topPlayed('TopPlayed');

  const LinkFacet(this.field);
  final String field;
}

/// The identical JSON string is used by catalog, locate, playback and
/// the native paging cursor. Never truncate a mixed filter expression.
String? encodeLinkFilters(Iterable<Object> filters) {
  final items = filters.toList();
  if (items.isEmpty) return null;
  final raw = jsonEncode(items);
  if (items.length > 32 || utf8.encode(raw).length > 4096) {
    throw const LinkException('Catalog filters too large');
  }
  return raw;
}

class LinkCatalogEntry {
  LinkCatalogEntry.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      title = json['title'] as String,
      subtitle = json['subtitle'] as String? ?? '',
      coverId = json['coverId'] as String?,
      count = json['count'] as int?,
      canPlay = json['canPlay'] == true,
      metadata = Map.unmodifiable(json);

  final String id, kind, title, subtitle;
  final String? coverId;
  final int? count;
  final bool canPlay;
  final Map<String, dynamic> metadata;
  bool get mqa => metadata['mqa'] == true;
  bool get canDownload =>
      (kind == 'track' || kind == 'song') &&
      canPlay &&
      metadata['canDownload'] != false &&
      // Older players return the entire image for a CUE track. Only accept
      // it when the server explicitly supports a standalone download.
      (metadata['canDownload'] == true ||
          !RegExp(
            r'^cue(/|$)',
            caseSensitive: false,
          ).hasMatch((metadata['codec'] as String? ?? '').trim()));
  String? get playlistItemId => metadata['playlistItemId'] as String?;
  bool get editablePlaylist => metadata['editablePlaylist'] == true;
  bool get manualPlaylistOrder => metadata['manualPlaylistOrder'] == true;
}

class LinkCatalogPage {
  LinkCatalogPage.fromJson(Map<String, dynamic> json)
    : total = json['total'] as int,
      page = json['page'] as int,
      pageSize = json['pageSize'] as int,
      parent = json['parent'] as Map<String, dynamic>?,
      supportsScopedSearch = json['supportsScopedSearch'] == true,
      supportsSorting = json['supportsSorting'] == true,
      supportsLocate = json['supportsLocate'] == true,
      supportsBrowse = json['supportsBrowse'] == true,
      facts = json['facts'] as Map<String, dynamic>?,
      entries = List.unmodifiable(
        (json['entries'] as List).cast<Map<String, dynamic>>().map(
          LinkCatalogEntry.fromJson,
        ),
      );

  final int total, page, pageSize;
  final bool supportsScopedSearch,
      supportsSorting,
      supportsBrowse,
      supportsLocate;
  final Map<String, dynamic>? parent, facts;
  final List<LinkCatalogEntry> entries;
  bool get hasNext => page * pageSize < total;
}

class LinkSourceRange {
  const LinkSourceRange({required this.startSeconds, this.endSeconds});

  factory LinkSourceRange.fromJson(Map<String, dynamic> json) {
    final start = (json['startSeconds'] as num).toDouble();
    final end = (json['endSeconds'] as num?)?.toDouble();
    if (!start.isFinite ||
        start < 0 ||
        (end != null && (!end.isFinite || end <= start))) {
      throw const FormatException('Echo Link 返回了无效的音源范围');
    }
    return LinkSourceRange(startSeconds: start, endSeconds: end);
  }

  final double startSeconds;
  final double? endSeconds;

  Duration get start =>
      Duration(microseconds: (startSeconds * 1000000).round());
  Duration? get end => endSeconds == null
      ? null
      : Duration(microseconds: (endSeconds! * 1000000).round());

  Map<String, dynamic> toJson() => {
    'startSeconds': startSeconds,
    'endSeconds': endSeconds,
  };
}

class LinkAudioStream {
  LinkAudioStream._(
    this.url,
    this.track, {
    this.expiresAt,
    this.mimeType,
    this.fileName,
    this.sourceRange,
  });

  final Uri url;
  final Map<String, dynamic> track;
  final DateTime? expiresAt;
  final String? mimeType, fileName;
  final LinkSourceRange? sourceRange;

  bool get requiresDsd {
    final mime = mimeType?.split(';').first.trim().toLowerCase();
    if (const {
      'audio/dsf',
      'audio/x-dsf',
      'audio/dff',
      'audio/x-dff',
      'audio/dsd',
      'audio/x-dsd',
      'audio/x-dff-dst',
      'audio/x-wavpack-dsd',
    }.contains(mime)) {
      return true;
    }
    final codec = (track['codec'] ?? (track['audio'] as Map?)?['codec']);
    if (codec is! String) return false;
    final label = codec.trim().toLowerCase().replaceFirst('cue/', '');
    return const {'dsd', 'dsf', 'dff', 'dst', 'wavpack dsd'}.contains(label) ||
        label.startsWith('dsd_');
  }
}

class LinkThumbnail {
  const LinkThumbnail(this.mimeType, this.bytes);

  final String mimeType;
  final Uint8List bytes;
}

typedef _ThumbnailKey = (String, int, String?);

class _ThumbnailRequest {
  _ThumbnailRequest(this.key);
  final _ThumbnailKey key;
  final result = Completer<LinkThumbnail?>();
  final stop = Completer<void>();
  int readers = 0;
}

class LinkCatalog {
  LinkCatalog(this._transport);

  final LinkTransport _transport;
  static const _peer = '/echo-link/peer/v1';
  final _thumbnails = <_ThumbnailKey, Future<LinkThumbnail?>>{};
  final _pending = <_ThumbnailKey, _ThumbnailRequest>{};
  final _waiting = <_ThumbnailRequest>[];
  int _loading = 0;

  Future<Map<String, dynamic>> device() =>
      _transport.json('GET', '$_peer/device');

  Future<String?> editPlaylist(
    String action, {
    String? id,
    String? name,
    List<String>? trackIds,
    String? itemId,
    String? anchorId,
    bool? before,
  }) async {
    final response = await _transport.json(
      'POST',
      '/echo-link/v1/library/playlist-edit',
      body: {
        'action': action,
        'id': ?id,
        'name': ?name,
        'trackIds': ?trackIds,
        'itemId': ?itemId,
        'anchorId': ?anchorId,
        'before': ?before,
      },
    );
    return response['id'] as String?;
  }

  Future<Map<String, String>> facets(
    LinkFacet facet, {
    Future<void>? abort,
  }) async {
    final json = await _transport.json(
      'GET',
      '$_peer/facets',
      query: {'field': facet.field},
      abort: abort,
    );
    return {
      for (final row in (json['values'] as List).take(512))
        if (row case {
          'value': String value,
          'label': String label,
        } when value.isNotEmpty && utf8.encode(value).length <= 256)
          value: label,
    };
  }

  Future<int?> locate({
    required LinkCatalogKind kind,
    String query = '',
    String? sort,
    String? filters,
    bool albumArtists = false,
    String? trackId,
    String? initial,
    bool random = false,
    Future<void>? abort,
  }) async {
    if (!const {
          LinkCatalogKind.songs,
          LinkCatalogKind.albums,
          LinkCatalogKind.artists,
        }.contains(kind) ||
        random && kind != LinkCatalogKind.songs ||
        initial != null &&
            (random ||
                trackId != null ||
                !RegExp(r'^[A-Z]$').hasMatch(initial)) ||
        trackId != null && (int.tryParse(trackId) ?? 0) <= 0 ||
        !random && trackId == null && initial == null) {
      throw ArgumentError('Invalid catalog lookup');
    }
    final json = await _transport.json(
      'GET',
      '$_peer/locate',
      query: {
        'kind': kind.name,
        if (query.isNotEmpty) 'q': query,
        'sort': ?sort,
        'filters': ?filters,
        if (albumArtists) 'albumArtists': '1',
        'id': ?trackId,
        'initial': ?initial,
        if (random) 'random': '1',
      },
      abort: abort,
    );
    final index = json['position'] as int?;
    if (index != null && index < 0) {
      throw const FormatException('Invalid catalog position');
    }
    return index;
  }

  Future<LinkCatalogPage> browse({
    LinkCatalogKind kind = LinkCatalogKind.songs,
    String bandCategory = '',
    bool directory = false,
    String? filters,
    bool albumArtists = false,
    String? detailLocale,
    String query = '',
    String? sort,
    int page = 1,
    LinkCatalogParent? parentKind,
    String? parentId,
    Future<void>? abort,
  }) async {
    if ((parentKind == null) != (parentId == null)) {
      throw ArgumentError('请同时指定曲库父项的类型和 ID');
    }
    final json = await _transport.json(
      'GET',
      '$_peer/catalog',
      query: {
        'kind': kind.name,
        if (kind == LinkCatalogKind.bands && directory) 'directory': '1',
        if (kind == LinkCatalogKind.bands && bandCategory.isNotEmpty)
          'bandCategory': bandCategory,
        'filters': ?filters,
        if (albumArtists) 'albumArtists': '1',
        if (detailLocale != null) ...{'details': '1', 'locale': detailLocale},
        'page': '$page',
        if (query.isNotEmpty) 'q': query,
        'sort': ?sort,
        if (parentKind != null) 'parentKind': parentKind.name,
        'parentId': ?parentId,
      },
      abort: abort,
    );
    return LinkCatalogPage.fromJson(json['catalog'] as Map<String, dynamic>);
  }

  /// [sourceRange] is opt-in. The player must apply the range before playback.
  Future<LinkAudioStream> stream(
    String id, {
    bool sourceRange = false,
    bool acceptDsd = true,
  }) async {
    final json = await _transport.json(
      'GET',
      '$_peer/stream',
      query: {'id': id, if (sourceRange) 'sourceRange': '1'},
    );
    final track = json['track'] as Map<String, dynamic>;
    final range = track['sourceRange'] as Map<String, dynamic>?;
    final result = LinkAudioStream._(
      _transport.mediaGrant(track['streamUrl']),
      Map.unmodifiable(track),
      mimeType: (track['audio'] as Map?)?['mimeType'] as String?,
      fileName: track['fileName'] as String?,
      sourceRange: range == null ? null : LinkSourceRange.fromJson(range),
    );
    return _checkDsdCapability(result, acceptDsd);
  }

  /// The companion route applies GPUI's mobile format policy and returns expiry.
  Future<LinkAudioStream> phoneStream(
    String id, {
    bool sourceRange = false,
    bool acceptDsd = false,
    bool acceptTta = false,
  }) async {
    final Map<String, dynamic> json;
    try {
      json = await _transport.json(
        'POST',
        '/echo-link/v1/library/tracks/${Uri.encodeComponent(id)}/stream',
        body: {
          'target': 'phone',
          'acceptDsd': acceptDsd,
          if (acceptTta) 'acceptTta': true,
          if (sourceRange) 'sourceRange': 1,
        },
      );
    } on LinkException catch (error) {
      // Older Players expose original DSD and TTA through the authenticated peer API.
      if (error.status != 415 ||
          error.code != 'unsupported_format' ||
          (!acceptDsd && !acceptTta)) {
        rethrow;
      }
      final original = await stream(
        id,
        sourceRange: sourceRange,
        acceptDsd: acceptDsd,
      );
      final mime = original.mimeType;
      if (!(acceptDsd && original.requiresDsd) &&
          !(acceptTta && mime == 'audio/x-tta')) {
        rethrow;
      }
      return original;
    }
    final range = json['sourceRange'] as Map<String, dynamic>?;
    final expiry = json['expiresAtEpochMs'] as int?;
    final result = LinkAudioStream._(
      _transport.mediaGrant(json['streamUrl']),
      Map.unmodifiable(json['track'] as Map),
      expiresAt: expiry == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiry, isUtc: true),
      mimeType: json['mimeType'] as String?,
      fileName: json['fileName'] as String?,
      sourceRange: range == null ? null : LinkSourceRange.fromJson(range),
    );
    return _checkDsdCapability(result, acceptDsd);
  }

  LinkAudioStream _checkDsdCapability(LinkAudioStream stream, bool acceptDsd) {
    if (!acceptDsd && stream.requiresDsd) {
      throw const LinkException(
        'This player does not support the original DSD stream',
        code: 'unsupported_format',
        status: 415,
      );
    }
    return stream;
  }

  /// Reads one byte through the same IP-bound grant used by the player.
  Future<void> probeStream(
    LinkAudioStream stream, {
    Future<void>? abort,
  }) async {
    final stop = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      _transport.mediaGrant(stream.url.toString()),
      abortTrigger: abort == null
          ? stop.future
          : Future.any([stop.future, abort]),
    );
    _transport.prepare(request, authenticated: false);
    request.headers['Range'] = 'bytes=0-0';
    final timer = Timer(LinkTransport.readTimeout, stop.complete);
    try {
      final response = await _transport.send(request);
      final range = response.headers['content-range'];
      if (response.statusCode != 206 ||
          range == null ||
          !RegExp(r'^bytes 0-0/([1-9][0-9]*|\*)$').hasMatch(range)) {
        if (response.statusCode >= 400) {
          throw _transport.responseError(response.statusCode);
        }
        throw const LinkException(
          'The server did not honor the range probe',
          code: 'mobileRangeUnsupported',
        );
      }
      final chunk = await response.stream.firstWhere(
        (bytes) => bytes.isNotEmpty,
        orElse: () => const [],
      );
      if (chunk.length != 1) {
        throw const LinkException(
          'The stream is empty',
          code: 'mobileEmptyAudio',
        );
      }
    } finally {
      timer.cancel();
      if (!stop.isCompleted) stop.complete();
    }
  }

  Future<Map<String, dynamic>?> lyrics(
    String trackId, {
    Future<void>? abort,
  }) async {
    final json = await _transport.json(
      'GET',
      '$_peer/lyrics',
      query: {'id': trackId},
      abort: abort,
    );
    return json['lyrics'] as Map<String, dynamic>?;
  }

  Future<LinkThumbnail?> thumbnail(
    String coverId, {
    int size = 160,
    String? songId,
    Future<void>? abort,
  }) {
    final edge = size <= 160
        ? 160
        : size <= 320
        ? 320
        : 512;
    final song = (int.tryParse(songId ?? '') ?? 0) > 0 ? songId : null;
    final key = (coverId, edge, song);
    final cached = _thumbnails.remove(key);
    if (cached != null) return _thumbnails[key] = cached;

    final request = _pending.putIfAbsent(key, () {
      final job = _ThumbnailRequest(key);
      _waiting.add(job);
      return job;
    });
    request.readers++;
    if (abort != null) {
      unawaited(
        abort.then((_) {
          if (--request.readers != 0 || request.result.isCompleted) return;
          _pending.remove(key);
          _waiting.remove(request);
          request.stop.complete();
          request.result.complete(null);
        }),
      );
    }
    _pumpThumbnails();
    return request.result.future;
  }

  void _pumpThumbnails() {
    // Rows entering the viewport take precedence over older prefetches.
    while (_loading < 2 && _waiting.isNotEmpty) {
      _loading++;
      unawaited(_loadThumbnail(_waiting.removeLast()));
    }
  }

  Future<void> _loadThumbnail(_ThumbnailRequest request) async {
    final key = request.key;
    Future<LinkThumbnail?> fetch() =>
        _fetchThumbnail(key.$1, key.$2, key.$3, request.stop.future);
    LinkThumbnail? image;
    try {
      try {
        image = await fetch();
      } on LinkException catch (error) {
        if (error.status != 429 && error.status != 503) rethrow;
        await Future.any([
          Future<void>.delayed(const Duration(milliseconds: 250)),
          request.stop.future,
        ]);
        if (request.stop.isCompleted) return;
        image = await fetch();
      }
      if (request.stop.isCompleted) return;
      if (_thumbnails.length >= 64) _thumbnails.remove(_thumbnails.keys.first);
      _thumbnails[key] = request.result.future;
    } on Object {
      // Leave failed reads out of the cache so a later visit can retry.
    } finally {
      if (!request.result.isCompleted) {
        _pending.remove(key);
        request.result.complete(image);
      }
      _loading--;
      _pumpThumbnails();
    }
  }

  Future<LinkThumbnail?> _fetchThumbnail(
    String coverId,
    int size,
    String? song,
    Future<void> abort,
  ) async {
    final json = await _transport.json(
      'GET',
      '$_peer/thumb',
      query: {'id': coverId, 'size': '$size', 'song': ?song},
      abort: abort,
    );
    if (json['image'] case {'mime': String mime, 'bytes': String bytes}) {
      return LinkThumbnail(mime, base64Decode(bytes));
    }
    return null;
  }
}
