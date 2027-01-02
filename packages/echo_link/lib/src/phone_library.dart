import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'catalog.dart';
import 'playback.dart';
import 'transport.dart';

enum PhoneLibraryState {
  inactive,
  starting,
  needsAddress,
  checkingAddress,
  sharing,
  reconnecting,
  failed,
}

class PhoneLibraryPublication {
  PhoneLibraryPublication(this.sessionId, this.baseUrl, this.token) {
    final octets = baseUrl.host.split('.');
    if (!_identifier.hasMatch(sessionId) ||
        !_identifier.hasMatch(token) ||
        baseUrl.scheme != 'http' ||
        baseUrl.userInfo.isNotEmpty ||
        baseUrl.hasQuery ||
        baseUrl.hasFragment ||
        (baseUrl.path.isNotEmpty && baseUrl.path != '/') ||
        baseUrl.port == 0 ||
        octets.length != 4 ||
        !octets.every((part) {
          final value = int.tryParse(part);
          return value != null && value >= 0 && value <= 255;
        })) {
      throw const FormatException('无效的 Echo Link 手机共享地址');
    }
  }

  static final _identifier = RegExp(r'^[A-Za-z0-9_-]{16,64}$');
  final String sessionId;
  final Uri baseUrl;
  final String token;

  Uri _media(String path, String trackId) {
    final id = base64Url.encode(utf8.encode(trackId)).replaceAll('=', '');
    return baseUrl.resolve('/echo-link/$path/$token/$id');
  }
}

class PhoneLibraryTrack {
  const PhoneLibraryTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.durationMs = 0,
    this.hasArtwork = false,
    this.audio,
    this.sourceRange,
  });

  final String id, title, artist;
  final String? album;
  final int durationMs;
  final bool hasArtwork;
  final Map<String, dynamic>? audio;
  final LinkSourceRange? sourceRange;
}

/// Native ownership of authorized local media, the HTTP listener and its expiry.
abstract interface class PhoneLibraryHost {
  Future<PhoneLibraryPublication> start(Uri peer, {required int listenPort});
  Future<void> renew(String sessionId);
  Future<List<PhoneLibraryTrack>> tracks(
    String sessionId,
    List<String> trackIds,
  );
  Future<void> stop(String sessionId);
}

/// Optional notification when Android revokes an active publication.
abstract interface class PhoneLibraryRevocations {
  Stream<String> get revocations;
}

/// One opt-in reverse share per companion session. Registration retries are
/// idempotent. Playback commands are submitted once.
class LinkPhoneLibrary {
  LinkPhoneLibrary(
    this._transport,
    this._host,
    this._ensurePlayer,
    this._command, {
    this.captureHandoff,
  });

  final Map<String, Object?>? Function()? captureHandoff;

  final LinkTransport _transport;
  final PhoneLibraryHost _host;
  final Future<void> Function() _ensurePlayer;
  final Future<RemotePlayback> Function(Map<String, dynamic>) _command;
  final _states = StreamController<PhoneLibraryState>.broadcast();
  final _leaseAge = Stopwatch();
  final _random = Random.secure();
  PhoneLibraryPublication? _publication;
  // Only retain local IDs, scoped to the current publication and PC queue.
  final _casts = <int, ({String prefix, List<String> ids})>{};

  ({List<String> ids, int index})? localQueueFor(RemotePlayback state) {
    final cast = _casts[_transport.activeZone];
    final occurrence = state.currentQueueId;
    if (_publication == null ||
        cast == null ||
        occurrence == null ||
        state.state == 'stopped' ||
        state.queueTotal != cast.ids.length ||
        cast.prefix !=
            "${state.epoch?.replaceAll('-', '')}.${state.queueRevision}:" ||
        !occurrence.startsWith(cast.prefix)) {
      return null;
    }
    final ordinal = int.tryParse(occurrence.substring(cast.prefix.length));
    if (ordinal == null || ordinal < 1 || ordinal > cast.ids.length) {
      return null;
    }
    return (ids: cast.ids, index: ordinal - 1);
  }

  Future<RemotePlayback> _cast(
    PhoneLibraryPublication publication,
    int zone,
    List<PhoneLibraryTrack> tracks,
    int index,
    Map<String, dynamic> command,
  ) async {
    final result = await _command(command);
    if (!identical(_publication, publication) ||
        zone != _transport.activeZone) {
      throw const LinkException('Cast target changed', code: 'stale_queue');
    }
    final epoch = result.epoch?.replaceAll('-', '');
    final prefix = '$epoch.${result.queueRevision}:';
    if (epoch != null &&
        result.queueRevision != null &&
        result.queueTotal == tracks.length &&
        result.currentQueueId == '$prefix${index + 1}' &&
        (command.containsKey('handoffFrom') ||
            result.title == tracks[index].title)) {
      _casts[zone] = (
        prefix: prefix,
        ids: List<String>.unmodifiable(tracks.map((t) => t.id)),
      );
    }
    return result;
  }

  Timer? _lease;
  Future<void>? _starting, _renewing, _stopping;
  StreamSubscription<String>? _revocations;
  int _generation = 0;
  bool _closed = false;
  PhoneLibraryState _state = PhoneLibraryState.inactive;
  Object? _failure;

  PhoneLibraryState get state => _state;
  Stream<PhoneLibraryState> get states => _states.stream;
  Object? get failure => _failure;

  Future<void> start({required String name, int listenPort = 0}) async {
    final stopping = _stopping;
    if (stopping != null) await stopping;
    if (_closed) throw const LinkException('Echo Link 会话已关闭');
    final starting = _starting;
    if (starting != null) return starting;
    if (_publication != null) return;
    final label = name.trim();
    if (label.isEmpty || utf8.encode(label).length > 80) {
      throw ArgumentError('手机共享名称须为 1 至 80 个 UTF-8 字节');
    }
    if (listenPort != 0 && (listenPort < 1024 || listenPort > 65535)) {
      throw ArgumentError('无效的手机共享端口');
    }
    _casts.clear();
    return _starting = _start(
      ++_generation,
      label,
      listenPort,
    ).whenComplete(() => _starting = null);
  }

  Future<void> _start(int generation, String name, int port) async {
    _setState(PhoneLibraryState.starting);
    try {
      await _ensurePlayer();
      _checkGeneration(generation);
      final host = _host;
      if (host is PhoneLibraryRevocations) {
        _revocations ??= (host as PhoneLibraryRevocations).revocations.listen((
          sessionId,
        ) {
          if (_publication?.sessionId == sessionId) unawaited(stop());
        });
      }
      final publication = await _host.start(
        _transport.target.origin,
        listenPort: port,
      );
      if (generation != _generation) {
        await _stopLocal(publication);
        _checkGeneration(generation);
      }
      _publication = publication;
      final state = await _register(publication, name);
      _checkGeneration(generation);
      await _host.renew(publication.sessionId);
      _checkGeneration(generation);
      _leaseAge
        ..reset()
        ..start();
      _setState(state);
      _schedule(
        publication,
        name,
        generation,
        state == PhoneLibraryState.sharing ? 60 : 5,
      );
    } catch (error) {
      if (generation == _generation) {
        final publication = _publication;
        _publication = null;
        if (publication != null) {
          await _stopLocal(publication);
          await _unregister(publication);
        }
        if (generation == _generation) {
          _setState(PhoneLibraryState.failed, error);
        }
      }
      rethrow;
    }
  }

  Future<PhoneLibraryState> _register(
    PhoneLibraryPublication publication,
    String name,
  ) async {
    final json = await _transport.json(
      'POST',
      '/echo-link/v1/phone-library',
      body: {
        'version': 1,
        'sessionId': publication.sessionId,
        'baseUrl': publication.baseUrl.origin,
        'token': publication.token,
        'name': name,
      },
    );
    if (json['version'] != 1 || json['registered'] != true) {
      throw const FormatException('电脑未确认手机共享注册');
    }
    if (json['needsAddress'] == true) return PhoneLibraryState.needsAddress;
    if (json['accessReady'] == false) return PhoneLibraryState.checkingAddress;
    return PhoneLibraryState.sharing;
  }

  void _schedule(
    PhoneLibraryPublication publication,
    String name,
    int generation,
    int delay,
  ) {
    _lease = Timer(Duration(seconds: delay), () {
      _renewing = _renew(
        publication,
        name,
        generation,
        delay,
      ).whenComplete(() => _renewing = null);
      unawaited(_renewing);
    });
  }

  Future<void> _renew(
    PhoneLibraryPublication publication,
    String name,
    int generation,
    int delay,
  ) async {
    try {
      final state = await _register(publication, name);
      if (generation != _generation) return;
      await _host.renew(publication.sessionId);
      if (generation != _generation) return;
      _leaseAge.reset();
      _setState(state);
      _schedule(
        publication,
        name,
        generation,
        state == PhoneLibraryState.sharing ? 60 : 5,
      );
    } catch (error) {
      if (generation != _generation) return;
      final retryIn = delay == 60 ? 5 : min(delay * 2, 30);
      if (_transient(error) &&
          _leaseAge.elapsed.inSeconds + retryIn + 6 < 180) {
        _setState(PhoneLibraryState.reconnecting, error);
        _schedule(publication, name, generation, retryIn);
      } else {
        _publication = null;
        await _stopLocal(publication);
        await _unregister(publication);
        if (generation == _generation) {
          _setState(PhoneLibraryState.failed, error);
        }
      }
    }
  }

  bool _transient(Object error) {
    if (error is! LinkException) return false;
    final status = error.status;
    return status == null ||
        status == 408 ||
        status == 429 ||
        (status >= 500 && status < 600 && status != 501);
  }

  Future<RemotePlayback> play(
    String trackId, {
    int positionMs = 0,
    int Function()? positionBeforeSend,
  }) async {
    if (positionMs < 0) throw ArgumentError('无效的投送起播位置');
    final publication = _shared();
    final expected = captureHandoff?.call();
    final zone = _transport.activeZone;
    final track = (await _tracks(publication, [trackId])).single;
    final item = _item(publication, track, track.id);
    final position = _castPosition(positionMs, positionBeforeSend, zone);
    return _cast(
      publication,
      zone,
      [track],
      0,
      {
        'command': 'playRemoteStream',
        'handoffFrom': ?expected,
        'target': 'pc',
        'positionMs': position,
        'streamUrl': item['streamUrl'],
        'track': item,
      },
    );
  }

  /// Start at the selected occurrence and pass the current track position.
  Future<RemotePlayback> replaceQueue(
    List<String> trackIds, {
    int startIndex = 0,
    int positionMs = 0,
    int Function()? positionBeforeSend,
  }) async {
    final publication = _shared();
    final ids = List<String>.of(trackIds);
    if (ids.isEmpty ||
        ids.length > 50 ||
        startIndex < 0 ||
        startIndex >= ids.length ||
        positionMs < 0) {
      throw ArgumentError('Echo Link 投送队列支持 1 至 50 个条目，起播条目须在队列内');
    }
    final expected = captureHandoff?.call();
    final zone = _transport.activeZone;
    final tracks = await _tracks(publication, ids);
    final batch = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final items = [
      for (final (index, track) in tracks.indexed)
        _item(publication, track, '$batch:$index'),
    ];
    final position = _castPosition(positionMs, positionBeforeSend, zone);
    return _cast(publication, zone, tracks, startIndex, {
      'command': 'queueReplaceRemote',
      'handoffFrom': ?expected,
      'target': 'pc',
      'startTrackId': items[startIndex]['id'],
      if (position != 0 || expected != null) 'positionMs': position,
      'items': items,
    });
  }

  int _castPosition(
    int positionMs,
    int Function()? positionBeforeSend,
    int zone,
  ) {
    if (zone != _transport.activeZone) {
      throw const LinkException('Playback zone changed', code: 'zone_changed');
    }
    final position = positionBeforeSend?.call() ?? positionMs;
    if (position < 0) throw ArgumentError('无效的投送起播位置');
    return position;
  }

  Future<List<PhoneLibraryTrack>> _tracks(
    PhoneLibraryPublication publication,
    List<String> ids,
  ) async {
    if (ids.any((id) => id.isEmpty || utf8.encode(id).length > 1024)) {
      throw ArgumentError('无效的本机曲目 ID');
    }
    final tracks = await _host.tracks(publication.sessionId, ids);
    if (!identical(publication, _shared())) {
      throw const LinkException('手机共享会话已切换');
    }
    if (tracks.length != ids.length ||
        tracks.indexed.any((row) => row.$2.id != ids[row.$1])) {
      throw const FormatException('本机曲库返回的曲目与投送队列不一致');
    }
    return tracks;
  }

  Map<String, dynamic> _item(
    PhoneLibraryPublication publication,
    PhoneLibraryTrack track,
    String occurrence,
  ) => {
    'id': occurrence,
    'title': track.title,
    'artist': track.artist,
    'album': ?track.album,
    'durationMs': track.durationMs,
    'streamUrl': publication._media('phone-stream', track.id).toString(),
    if (track.hasArtwork)
      'artworkUrl': publication._media('phone-art', track.id).toString(),
    'audio': ?track.audio,
    'sourceRange': ?track.sourceRange?.toJson(),
  };

  PhoneLibraryPublication _shared() {
    final publication = _publication;
    if (publication == null ||
        (_state != PhoneLibraryState.sharing &&
            _state != PhoneLibraryState.reconnecting)) {
      throw const LinkException(
        '请先开启手机曲库共享',
        code: 'phone_library_unavailable',
      );
    }
    return publication;
  }

  Future<void> stop() {
    final current = _stopping;
    if (current != null) return current;
    _generation++;
    _lease?.cancel();
    _leaseAge.stop();
    _casts.clear();
    final publication = _publication;
    _publication = null;
    final operations = [_starting, _renewing].nonNulls.toList();
    _setState(PhoneLibraryState.inactive);
    return _stopping = _stop(
      publication,
      operations,
    ).whenComplete(() => _stopping = null);
  }

  Future<void> _stop(
    PhoneLibraryPublication? publication,
    List<Future<void>> operations,
  ) async {
    if (publication != null) await _stopLocal(publication);
    for (final operation in operations) {
      try {
        await operation;
      } catch (_) {
        // A cancelled start still needs to be followed by the DELETE.
      }
    }
    if (publication != null) await _unregister(publication);
  }

  Future<void> _stopLocal(PhoneLibraryPublication publication) async {
    try {
      await _host.stop(publication.sessionId);
    } on Exception {
      // A detached engine stops its listener; the native lease also expires.
    }
  }

  Future<void> _unregister(PhoneLibraryPublication publication) async {
    try {
      await _transport.json(
        'DELETE',
        '/echo-link/v1/phone-library/${publication.sessionId}',
      );
    } on Exception {
      // The PC will expire the registration when it is offline or revoked.
    }
  }

  void _checkGeneration(int generation) {
    if (_generation != generation) throw const LinkException('手机共享已关闭');
  }

  void _setState(PhoneLibraryState value, [Object? error]) {
    _failure = error;
    if (_state == value) return;
    _state = value;
    _states.add(value);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await stop();
    await _revocations?.cancel();
    unawaited(_states.close());
  }
}
