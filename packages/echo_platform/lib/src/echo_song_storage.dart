import 'package:echo_link/echo_link.dart';
import 'package:flutter/services.dart';

class EchoSongStorage implements LinkSongStorage {
  const EchoSongStorage({this.saveToDownloads});

  final bool Function()? saveToDownloads;

  static const _channel = MethodChannel('app.echo.platform/link/song-files');
  static const _chunkSize = 128 * 1024;

  @override
  Future<LinkSongSource> openTrack(String trackId) async {
    final reply = (await _channel.invokeMapMethod<String, Object?>(
      'openTrack',
      {'trackId': trackId},
    ))!;
    return _AndroidSongSource(
      reply['id'] as String,
      reply['name'] as String,
      reply['size'] as int,
    );
  }

  @override
  Future<LinkSavedSong> save(
    String name,
    int size,
    Stream<List<int>> bytes, {
    required bool Function() cancelled,
  }) async {
    _check(cancelled);
    final id = (await _channel.invokeMethod<String>('begin', {
      'name': name,
      'size': size,
      'downloads': saveToDownloads?.call() == true,
    }))!;
    var committed = false;
    try {
      _check(cancelled);
      final buffer = Uint8List(_chunkSize);
      var used = 0;
      Future<void> write(Uint8List data) async {
        _check(cancelled);
        await _channel.invokeMethod<void>('write', {'id': id, 'bytes': data});
      }

      await for (final chunk in bytes) {
        _check(cancelled);
        final data = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        var offset = 0;
        while (offset < data.length) {
          if (used == 0 && data.length - offset >= _chunkSize) {
            await write(
              Uint8List.sublistView(data, offset, offset + _chunkSize),
            );
            offset += _chunkSize;
          } else {
            final count = (data.length - offset).clamp(0, _chunkSize - used);
            buffer.setRange(used, used + count, data, offset);
            used += count;
            offset += count;
            if (used == _chunkSize) {
              await write(buffer);
              used = 0;
            }
          }
        }
      }
      if (used != 0) await write(Uint8List.sublistView(buffer, 0, used));
      _check(cancelled);
      final file = (await _channel.invokeMapMethod<String, Object?>('commit', {
        'id': id,
      }))!;
      committed = true;
      return LinkSavedSong(
        file['name'] as String,
        file['size'] as int,
        file['handle'] as String,
      );
    } finally {
      if (!committed) await _close(id);
    }
  }

  static void _check(bool Function() cancelled) {
    if (cancelled()) throw const LinkException('Echo Link 传歌已取消');
  }

  static Future<void> _close(String id) async {
    try {
      await _channel.invokeMethod<void>('close', {'id': id});
    } on PlatformException {
      // An engine detach also tears down its native file handles.
    } on MissingPluginException {
      // The native engine has already detached.
    }
  }
}

class _AndroidSongSource implements LinkSongSource {
  _AndroidSongSource(this._id, this.name, this.size);

  final String _id;
  @override
  final String name;
  @override
  final int size;

  @override
  Stream<List<int>> get bytes async* {
    while (true) {
      final data = (await EchoSongStorage._channel.invokeMethod<Uint8List>(
        'read',
        {'id': _id},
      ))!;
      if (data.isEmpty) return;
      yield data;
    }
  }

  @override
  Future<void> close() => EchoSongStorage._close(_id);
}
