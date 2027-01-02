import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/localization.dart';
import '../library/device_track.dart';
import '../library/track.dart';
import '../player/player_controller.dart';
import '../player/signal_path.dart';
import '../settings/output_info.dart';
import 'duo_protocol.dart';
import 'duo_upper_link.dart';

/// Engine A owns playback. B receives projections of the native queue, never a
/// second MediaController. An engine generation scopes every command and reply.
class DuoSession extends ChangeNotifier {
  DuoSession({
    required this.player,
    required this.playback,
    required this.output,
    required this.isLocal,
    required this.onDisplay,
    required this.onFailure,
    required this.outputInfo,
    required this.signalPath,
    required this.l10n,
    this.usbDiagnostics,
    this.library,
  }) {
    duoBridge.setMessageHandler(_receive);
    output.addListener(_outputChanged);
    DuoUpperLink.instance.addListener(_upperChanged);
    unawaited(_discover());
  }

  final PlayerController player;
  final LocalPlayback playback;
  final Listenable output;
  final bool Function() isLocal;
  final ValueChanged<bool> onDisplay;
  final VoidCallback onFailure;

  /// Read the player on demand for the deck's output panel. Every string is
  /// produced here with the single-screen texts, so the deck only lays it out.
  /// All three return null once the shell is unmounted; [signalPath] also does
  /// while no track is loaded.
  final OutputInfo? Function() outputInfo;
  final SignalPath? Function() signalPath;
  final AppLocalizations? Function() l10n;

  /// Raw USB diagnostics for the deck's diagnostics page, straight from
  /// native. Null once the shell is unmounted; the deck lays the map out.
  final Future<Map<String, Object?>>? Function()? usbDiagnostics;

  /// The device catalog behind the deck's library pages. Null on hosts
  /// without one: reads answer `unsupported` and plays answer `unavailable`.
  final LocalMusicLibrary? library;
  static const _queue = LocalPlaybackQueue();

  /// Recently answered covers, keyed by track and size. Artwork extraction is
  /// the expensive part of a scroll; the deck asks per cell and revisits.
  static const _artworkLimit = 128;
  final _artwork = <String, Uint8List>{};

  bool _available = false;
  bool _disposed = false;
  bool _requested = false;

  /// 下屏目前认定的「上屏是静态歌词」，只在与上屏不一致时才发消息。
  bool _sentStaticLyrics = false;
  int? _engine;
  int _lastEngine = 0;
  int _seq = 0, _lastRequest = 0, _load = 0;
  int? _observedRevision, _observedIndex;
  LocalQueueSnapshot? _snapshot;
  Map<String, Object?>? _lastOutput;
  Timer? _timer;
  Future<void> _commands = Future.value();

  bool get available => _available && isLocal() && !_requested;
  bool get active => _engine != null;

  String? _localeTag;
  set localeTag(String tag) {
    if (_localeTag == tag) return;
    _localeTag = tag;
    _send({'type': 'locale', 'tag': tag});
  }

  Future<void> _discover() async {
    final response = await duoBridge.send({'type': 'status'});
    if (_disposed || response is! Map) return;
    _available = response['available'] == true;
    notifyListeners();
    if (response['launch'] == true && available) await start();
  }

  void _outputChanged() {
    if (_requested && !isLocal()) exit();
    notifyListeners();
  }

  /// 上屏换成或离开静态歌词时告诉下屏：它据此亮出或收起翻页键。
  void _upperChanged() {
    final isStatic = DuoUpperLink.instance.staticLyrics;
    if (!active || isStatic == _sentStaticLyrics) return;
    _sentStaticLyrics = isStatic;
    _send({'type': 'lyrics', 'static': isStatic});
  }

  Future<void> start() async {
    if (_disposed || !available) return;
    _requested = true;
    notifyListeners();
    final accepted = await duoBridge.send({'type': 'start'});
    if (!_disposed && accepted != true && !active) {
      _requested = false;
      notifyListeners();
      onFailure();
    }
  }

  void exit() {
    if (!_requested) return;
    _requested = false;
    _detach();
    unawaited(duoBridge.send({'type': 'exit'}));
    notifyListeners();
  }

  void _detach() {
    _load++;
    _snapshot = null;
    _lastOutput = null;
    _sentStaticLyrics = false;
    _observedRevision = _observedIndex = null;
    _timer?.cancel();
    _timer = null;
    if (!active) return;
    _engine = null;
    _commands = Future.value();
    player.removeListener(_sync);
    if (!_disposed) onDisplay(false);
  }

  @override
  void dispose() {
    _disposed = true;
    output.removeListener(_outputChanged);
    DuoUpperLink.instance.removeListener(_upperChanged);
    duoBridge.setMessageHandler(null);
    _detach();
    if (_requested) unawaited(duoBridge.send({'type': 'exit'}));
    super.dispose();
  }

  Future<Object?> _receive(Object? raw) async {
    if (_disposed || raw is! Map) return null;
    final id = raw['engineId'];
    switch (raw['type']) {
      case 'available':
        _available = raw['available'] == true;
        notifyListeners();
        return true;
      case 'ready':
        if (!_requested || !isLocal() || id is! int) return false;
        if (_engine == id) return true;
        if (id <= _lastEngine) return false;
        _detach();
        _lastEngine = id;
        _engine = id;
        _lastRequest = _seq = 0;
        player.addListener(_sync);
        onDisplay(true);
        if (_localeTag case final tag?) _send({'type': 'locale', 'tag': tag});
        // 新引擎从「不是静态歌词」起算，上屏此刻的状态要补发一次。
        if (DuoUpperLink.instance.staticLyrics) {
          _sentStaticLyrics = true;
          _send({'type': 'lyrics', 'static': true});
        }
        _sync();
        return true;
      case 'detached':
        if (active && id != _engine) return false;
        _detach();
        final reason = raw['reason'];
        const transient = {
          'background',
          'removed',
          'replaced',
          'dismissed',
          'retry',
        };
        if (!transient.contains(reason)) {
          _requested = false;
          if (reason != 'exit' && reason != 'probe') onFailure();
        }
        notifyListeners();
        return true;
      case 'command':
      case 'refresh':
      case 'query':
        final request = raw['requestId'];
        if (!active ||
            id != _engine ||
            request is! int ||
            request <= _lastRequest) {
          return {
            'requestId': request,
            'ok': false,
            'error': 'stale',
            // A read always answers with the same four keys.
            if (raw['type'] == 'query') 'data': null,
          };
        }
        _lastRequest = request;
        // A read never queues behind playback, so a stuck command cannot
        // keep the output panel waiting.
        if (raw['type'] == 'query') return _answer(raw);
        final age = Stopwatch()..start();
        final result = _commands.then((_) => _execute(raw, age));
        _commands = result.then<void>((_) {});
        return result;
      default:
        return null;
    }
  }

  Future<Map<String, Object?>> _execute(Map data, Stopwatch age) async {
    final id = data['engineId'];
    Map<String, Object?> result([String? error]) => {
      'requestId': data['requestId'],
      'ok': error == null,
      'error': error,
    };
    if (!active || id != _engine || !isLocal()) return result('stale');
    final remaining = duoCommandTimeout - age.elapsed;
    if (remaining <= Duration.zero) return result('timeout');
    try {
      if (data['type'] == 'refresh') {
        await _reload();
        return result();
      }
      final state = player.nativeState;
      switch (data['action']) {
        case 'playQueueItem':
          final snapshot = _snapshot;
          final index = data['index'];
          if (snapshot == null ||
              snapshot.revision != state.queueRevision ||
              data['queueRevision'] != snapshot.revision ||
              index is! int ||
              index < 0 ||
              index >= snapshot.tracks.length ||
              snapshot.tracks[index].id != data['trackId']) {
            unawaited(_reload());
            return result('queueChanged');
          }
          // Same revision-checked, occurrence-preserving path as NativeQueueList.
          await _queue.edit(
            LocalQueueAction.play,
            snapshot.revision,
            index: index,
          );
        case 'toggle':
          if (player.track == null) return result('unavailable');
          await playback.toggle();
        case 'previous':
          if (!player.hasPrevious) return result('unavailable');
          await playback.previous();
        case 'next':
          if (!player.hasNext) return result('unavailable');
          await playback.next();
        case 'cyclePlayMode':
          // Radio and podcasts have no play mode; the single screen ignores
          // the key there too. Everything else follows its exact rotation.
          if (player.isRadio || player.isPodcast) return result('unavailable');
          player.playMode = player.nextPlayMode;
        case 'setExclusive':
          // The session only exists for native playback, so there is no
          // settings fallback as on the single screen.
          final enabled = data['enabled'];
          if (enabled is! bool) return result('unavailable');
          await playback.setExclusive(enabled);
        case 'seek':
          final pos = data['positionMs'];
          if (pos is! int ||
              player.isRadio ||
              player.track == null ||
              player.duration <= Duration.zero ||
              data['queueRevision'] != state.queueRevision ||
              data['currentIndex'] != state.queueIndex) {
            return result('unavailable');
          }
          await playback.seek(
            Duration(
              milliseconds: pos.clamp(0, player.duration.inMilliseconds),
            ),
          );
        case 'playLibrary':
          final library = this.library;
          if (library == null) return result('unavailable');
          final error = await _playLibrary(data, library, remaining);
          if (error != null) return result(error);
        case 'lyricScroll':
          // 下屏替上屏翻静态歌词：方向只认 ±1，一页有多少归上屏自己算。
          final direction = data['direction'];
          if (!DuoUpperLink.instance.staticLyrics ||
              direction is! int ||
              direction == 0) {
            return result('unavailable');
          }
          DuoUpperLink.instance.page(direction.sign);
        default:
          return result('unsupported');
      }
      if (id == _engine && data['action'] != 'lyricScroll') _sync();
      return result();
    } on TimeoutException {
      return result('timeout');
    } on PlatformException catch (error) {
      if (id == _engine) unawaited(_reload());
      return result(error.code == 'queueChanged' ? 'queueChanged' : 'failed');
    } on Exception {
      return result('failed');
    }
  }

  /// Playing an album from the deck's library, like the single screen: the
  /// pick replaces the queue with that album's tracks. A pick the album no
  /// longer contains answers `libraryChanged` instead of playing a different
  /// song.
  Future<String?> _playLibrary(
    Map data,
    LocalMusicLibrary library,
    Duration remaining,
  ) async {
    final trackId = data['trackId'];
    if (trackId is! String || trackId.isEmpty) return 'failed';
    final kind = data['kind'];
    List<Track> queue;
    int start;
    switch (kind) {
      case 'album':
        final albumId = data['albumId'];
        if (albumId is! String || albumId.isEmpty) return 'failed';
        // Time spent behind a previous command counts against the deck's timeout.
        final rows = await library.albumTracks(albumId).timeout(remaining);
        // Album lookup can outlive the deck or a switch away from local output.
        if (!active || data['engineId'] != _engine || !isLocal()) {
          return 'stale';
        }
        final index = rows.indexWhere((row) => row.id == trackId);
        if (index < 0) return 'libraryChanged';
        queue = [for (final row in rows) displayDeviceTrack(row)];
        start = index;
      default:
        return 'unsupported';
    }
    player.play(queue[start], queue: queue, startIndex: start);
    return null;
  }

  void _send(Map<String, Object?> message) {
    if (active) unawaited(duoBridge.send({...message, 'engineId': _engine}));
  }

  /// The deck's headline. Goes out only when something in it changed, and
  /// again whenever a deck comes ready.
  void _sendOutput() {
    final info = outputInfo();
    if (info == null) return;
    final data = {
      'device': info.device,
      'mode': info.mode,
      // Native reports no format while paused; the deck must not infer one.
      'format':
          info.sampleRateHz == null &&
              info.bitDepth == null &&
              info.dsdRateHz == null
          ? null
          : info.format,
      'usb': info.usb,
      'exclusive': info.exclusive,
    };
    if (mapEquals(data, _lastOutput)) return;
    _lastOutput = data;
    _send({'type': 'output', ...data});
  }

  /// Answers a read-only `query`. Shares the request counter with playback
  /// commands, so a replayed or out-of-order request is refused the same way.
  Future<Map<String, Object?>> _answer(Map request) async {
    final id = request['engineId'];
    Map<String, Object?> reply(Object? data, [String? error]) => {
      'requestId': request['requestId'],
      'ok': error == null,
      'error': error,
      'data': data,
    };
    if (!active || id != _engine || !isLocal()) return reply(null, 'stale');
    try {
      switch (request['what']) {
        case 'signalPath':
          final path = signalPath();
          // No track loaded is a normal answer, not a failure.
          if (path == null) return reply(null);
          final strings = l10n();
          return strings == null
              ? reply(null, 'failed')
              : reply(_pathMap(path, strings));
        case 'usbDiagnostics':
          // The raw native map goes over unchanged, empty or partial
          // included: it is a state, not a failure.
          final read = usbDiagnostics;
          return read == null ? reply(null, 'failed') : reply(await read());
        case 'libraryAlbums':
          final library = this.library;
          if (library == null) return reply(null, 'unsupported');
          final offset = _pageOffset(request['offset']);
          final page = await library.albums(
            offset: offset,
            limit: _pageLimit(request['limit'], 60, 120),
          );
          return reply({
            'total': page.totalCount,
            'offset': offset,
            'items': [for (final album in page.albums) _albumMap(album)],
          });
        case 'libraryAlbumTracks':
          final library = this.library;
          if (library == null) return reply(null, 'unsupported');
          final albumId = request['albumId'];
          if (albumId is! String || albumId.isEmpty) {
            return reply(null, 'failed');
          }
          final rows = await library.albumTracks(albumId);
          return reply({
            'albumId': albumId,
            'total': rows.length,
            'items': [for (final track in rows) _songMap(track)],
          });
        case 'libraryArtwork':
          final library = this.library;
          if (library == null) return reply(null, 'unsupported');
          final trackId = request['trackId'];
          final size = request['size'];
          if (trackId is! String || trackId.isEmpty || size is! int) {
            return reply(null, 'failed');
          }
          return reply(await _artworkBytes(trackId, size));
        default:
          return reply(null, 'unsupported');
      }
    } catch (_) {
      // Diagnostics must never break the bridge; the deck retries on its own.
      return reply(null, 'failed');
    }
  }

  int _pageOffset(Object? offset) => offset is int && offset > 0 ? offset : 0;

  int _pageLimit(Object? limit, int fallback, int max) =>
      limit is int && limit > 0 ? math.min(limit, max) : fallback;

  Map<String, Object?> _albumMap(LocalMusicAlbum album) => {
    'id': album.id,
    'title': album.title,
    'artist': album.albumArtist,
    if (album.year != null) 'year': album.year,
    'trackCount': album.trackCount,
    if (album.lead?.hasArtwork == true) 'coverId': album.lead!.id,
  };

  Map<String, Object?> _songMap(LocalMusicTrack track) => {
    'id': track.id,
    'title': track.title,
    'artist': track.artist,
    if (track.album != null) 'album': track.album,
    'durationMs': track.duration.inMilliseconds,
    'favorite': track.favorite,
    if (track.trackNumber != null) 'trackNumber': track.trackNumber,
    if (track.discNumber != null) 'discNumber': track.discNumber,
  };

  Future<Map<String, Object?>> _artworkBytes(String trackId, int size) async {
    final key = '$trackId:$size';
    final hit = _artwork.remove(key);
    if (hit != null) {
      _artwork[key] = hit;
      return {'bytes': hit};
    }
    final bytes = await const LocalCollections().artwork(trackId, size);
    if (bytes != null) {
      if (_artwork.length >= _artworkLimit) {
        _artwork.remove(_artwork.keys.first);
      }
      _artwork[key] = bytes;
    }
    return {'bytes': bytes};
  }

  Map<String, Object?> _endMap(SignalEnd end) => {
    'label': end.label,
    'value': end.value,
    'detail': end.detail,
  };

  /// Icons stay behind: the deck picks its own from `kind`.
  Map<String, Object?> _pathMap(SignalPath path, AppLocalizations strings) => {
    'verdict': path.verdict.label(strings),
    'integrity': path.integrity.name,
    'source': _endMap(path.source),
    'output': _endMap(path.output),
    'stages': [
      for (final stage in path.stages)
        {
          'kind': stage.kind.name,
          'title': stage.title,
          'value': stage.value,
          'format': stage.format,
          'mark': stage.mark.name,
          'integrity': stage.integrity.name,
          'facts': [
            for (final fact in stage.facts)
              {'label': fact.label, 'value': fact.value, 'muted': fact.muted},
          ],
        },
    ],
  };

  void _sync() {
    if (!active) return;
    final state = player.nativeState;
    final revisionChanged = state.queueRevision != _observedRevision;
    final indexChanged = state.queueIndex != _observedIndex;
    _observedRevision = state.queueRevision;
    _observedIndex = state.queueIndex;
    if (revisionChanged) {
      _snapshot = null;
      unawaited(_reload());
    } else if (indexChanged && _snapshot != null) {
      // Selecting a different occurrence does not change the track list.
      _send({
        'type': 'queueIndex',
        'revision': state.queueRevision,
        'currentIndex': state.queueIndex,
      });
    }
    _anchor();
    if (state.playing && !state.buffering) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _anchor(),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
    _sendOutput();
  }

  Future<void> _reload() async {
    final request = ++_load;
    try {
      final snapshot = await _queue
          .snapshot(isCurrent: () => request == _load && active)
          .timeout(const Duration(seconds: 5));
      if (request != _load || !active) return;
      if (snapshot.revision != player.nativeState.queueRevision) {
        _send({'type': 'queueError'});
        return;
      }
      _snapshot = snapshot;
      _sendQueue(snapshot);
      _anchor();
    } on Exception {
      if (request == _load) _send({'type': 'queueError'});
    }
  }

  void _sendQueue(LocalQueueSnapshot snapshot) {
    _send({
      'type': 'queueSnapshot',
      'revision': snapshot.revision,
      'currentIndex': player.nativeState.queueIndex,
      'items': [
        for (final item in snapshot.tracks)
          {
            'id': item.id,
            'title': item.title,
            'artist': item.artist,
            'durationMs': item.duration.inMilliseconds,
          },
      ],
    });
  }

  void _anchor() {
    final state = player.nativeState;
    _send({
      'type': 'playback',
      'seq': ++_seq,
      'revision': state.queueRevision,
      'currentIndex': state.queueIndex,
      'positionMs': player.position.inMilliseconds,
      'durationMs': player.duration.inMilliseconds,
      'playing': state.playing,
      'speed': player.speed,
      'buffering': state.buffering,
      // Native buffering implies playWhenReady; it must not advance the clock.
      'playIntent': state.playing || state.buffering,
      'canSeek': !player.isRadio && player.duration > Duration.zero,
      'hasTrack': player.track != null,
      'hasNext': player.hasNext,
      'hasPrevious': player.hasPrevious,
      'playMode': player.playMode.name,
      'canCycleMode': !player.isRadio && !player.isPodcast,
    });
  }
}
