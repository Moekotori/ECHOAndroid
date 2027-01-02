import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'catalog.dart';
import 'playback.dart';
import 'transport.dart';

/// A single playback instance. Progress and queue edits do not restart reads.
class LinkPlayingMedia {
  LinkPlayingMedia(
    this._transport,
    this._catalog,
    this._now,
    this._zone, {
    required this.paired,
  });

  final LinkTransport _transport;
  final LinkCatalog _catalog;
  final RemotePlayback _now;
  final int _zone;
  final bool paired;
  final _stop = Completer<void>();
  Future<Uint8List?>? _artwork;

  bool matches(RemotePlayback now, int zone) =>
      !_stop.isCompleted &&
      zone == _zone &&
      now.epoch == _now.epoch &&
      now.playbackId == _now.playbackId &&
      now.trackId == _now.trackId &&
      now.title == _now.title &&
      now.artist == _now.artist &&
      now.album == _now.album &&
      now.artworkId == _now.artworkId &&
      (now.state == 'loading') == (_now.state == 'loading');

  void close() {
    if (!_stop.isCompleted) _stop.complete();
    _artwork = null;
  }

  String? get _localId =>
      (int.tryParse(_now.trackId ?? '') ?? 0) > 0 ? _now.trackId : null;
  bool get canReadLyrics =>
      !_stop.isCompleted &&
      (paired && _now.playbackId != null || _localId != null);

  Future<Map<String, dynamic>?> lyrics({Future<void>? abort}) async {
    if (!canReadLyrics) return null;
    final cancel = abort == null
        ? _stop.future
        : Future.any([abort, _stop.future]);
    final id = _now.playbackId;
    if (paired && id != null) {
      try {
        final json = await _transport.json(
          'GET',
          '/echo-link/v2/big-screen/lyrics',
          query: {'playbackId': id},
          abort: cancel,
          maxBytes: 512 * 1024,
        );
        if (_stop.isCompleted) return null;
        // The desktop has already applied the CUE origin and track offset.
        return switch (json) {
          {'kind': 'synced', 'lyrics': String text} => {
            'kind': 'synced',
            'syncedText': text,
          },
          {'kind': 'plain', 'lyrics': String text} => {
            'kind': 'plain',
            'plainText': text,
          },
          {'kind': 'instrumental'} => {'kind': 'instrumental'},
          _ => throw const FormatException('Invalid current lyrics'),
        };
      } on LinkException catch (error) {
        if (error.status != 404) rethrow;
        if (error.code == 'lyrics_not_found') return null;
      }
    }
    final track = _localId;
    if (track == null || _stop.isCompleted) return null;
    final response = await _catalog.lyrics(track, abort: cancel);
    return _stop.isCompleted ? null : response;
  }

  Future<Uint8List?>? get artwork {
    if (_stop.isCompleted ||
        _now.state == 'loading' ||
        !paired && _now.artworkId == null) {
      return null;
    }
    return _artwork ??= _loadArtwork();
  }

  Future<Uint8List?> _loadArtwork() async {
    final end = Completer<void>();
    try {
      if (!paired) {
        final image = await _catalog.thumbnail(
          _now.artworkId!,
          size: 320,
          songId: _localId,
        );
        return _stop.isCompleted ? null : image?.bytes;
      }
      final request = http.AbortableRequest(
        'GET',
        _transport.endpoint('/echo-link/v2/artwork/current'),
        abortTrigger: Future.any([end.future, _stop.future]),
      );
      _transport.prepare(request);
      Future<Uint8List?> read() async {
        final response = await _transport.send(request);
        final mime = response.headers['content-type']
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        const limit = 8 * 1024 * 1024;
        if (response.statusCode != 200 ||
            (response.contentLength ?? 0) > limit ||
            !const {
              'image/jpeg',
              'image/png',
              'image/webp',
              'image/gif',
            }.contains(mime)) {
          await response.stream.listen(null).cancel();
          return null;
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (_stop.isCompleted || bytes.length + chunk.length > limit) {
            return null;
          }
          bytes.add(chunk);
        }
        return bytes.isEmpty || _stop.isCompleted ? null : bytes.takeBytes();
      }

      return await read().timeout(LinkTransport.readTimeout);
    } on Exception {
      return null;
    } finally {
      end.complete();
    }
  }
}
