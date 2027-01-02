import 'dart:async';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'catalog.dart';
import 'collection_sync.dart';
import 'connection.dart';
import 'dsp.dart';
import 'events.dart';
import 'outputs.dart';
import 'phone_library.dart';
import 'playback.dart';
import 'playing_media.dart';
import 'plugins.dart';
import 'song_files.dart';
import 'transfers.dart';
import 'transport.dart';

class LinkDevice {
  LinkDevice.fromJson(Map<String, dynamic> json, this.role, this.authorization)
    : id = (json['device'] as Map)['id'] as String?,
      name = (json['device'] as Map)['name'] as String,
      capabilities = Map.unmodifiable(json['capabilities'] as Map? ?? {});

  final String? id;
  final String name;
  final LinkRole role;
  final LinkAuthorization authorization;
  final Map<String, dynamic> capabilities;

  bool get canControlPlayback => role == LinkRole.player;
  bool get canQueueTrack =>
      canControlPlayback && capabilities['queueTrack'] == true;
  bool get canRandomQueue =>
      canControlPlayback && capabilities['randomQueue'] == true;
  bool get canControlOutput =>
      canControlPlayback &&
      authorization == LinkAuthorization.paired &&
      capabilities['outputControl'] == 1;
  bool get canControlPlugins =>
      canControlPlayback &&
      authorization == LinkAuthorization.paired &&
      capabilities['pluginControl'] == true;

  // Older v2 players omitted songTransfers even when the companion API was enabled.
  bool get canTransferSongs =>
      canControlPlayback && capabilities['songTransfers'] != false;
  bool get canUploadLyrics =>
      canControlPlayback &&
      authorization == LinkAuthorization.paired &&
      capabilities['lyricsUpload'] == true;

  int get activeZone => capabilities['activeZone'] == 2 ? 2 : 1;
  List<int> get playbackZones =>
      canControlPlayback &&
          capabilities['playbackZones'] is List &&
          (capabilities['playbackZones'] as List).contains(2)
      ? const [1, 2]
      : const [1];

  bool get canControlDsp =>
      canControlPlayback &&
      authorization == LinkAuthorization.paired &&
      capabilities['dspControl'] == 1;

  bool get dspNeedsPairing =>
      canControlPlayback &&
      authorization != LinkAuthorization.paired &&
      capabilities['dspControlRequiresPairing'] == true;

  bool supportsPlaybackAction(String action) =>
      canControlPlayback &&
      (authorization == LinkAuthorization.paired ||
          capabilities['companionPlaybackControls'] == true) &&
      switch (capabilities['playbackActions']) {
        final List actions => actions.contains(action),
        _ =>
          authorization == LinkAuthorization.paired &&
              action == 'playQueueItem',
      };

  bool supportsPlaybackOrder(LinkPlaybackOrder order) =>
      switch (capabilities['playbackOrders']) {
        final List orders => orders.contains(order.wireValue),
        _ => switch (order) {
          LinkPlaybackOrder.sequential ||
          LinkPlaybackOrder.shuffle ||
          LinkPlaybackOrder.repeatOne => true,
          _ => false,
        },
      };
}

class CompanionSession implements RemoteSession {
  CompanionSession(
    LinkTarget target, {
    http.Client? client,
    LinkCredentialStore? credentials,
    PhoneLibraryHost? phoneLibraryHost,
    LinkSongStorage? songStorage,
    String clientName = 'ECHO Mobile',
    String? platform,
  }) : _phoneLibraryHost = phoneLibraryHost,
       _songStorage = songStorage,
       _transport = LinkTransport(
         target,
         client: client,
         credentials: credentials,
         clientName: clientName,
         platform: platform,
       );

  final LinkTransport _transport;
  final PhoneLibraryHost? _phoneLibraryHost;
  final LinkSongStorage? _songStorage;
  final _random = Random.secure();
  LinkTarget get target => _transport.target;
  bool get credentialSaveFailed => _transport.credentialSaveFailed;

  late final _publicationId = List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  Future<void>? _presenceWrites;
  bool _presenceMayBeVisible = false;

  Future<void> updatePhonePresence({
    String? title,
    String artist = '',
    String? album,
    int? durationMs,
    int? positionMs,
    double? playbackRate,
  }) {
    if (_closed) return Future.error(const LinkException('Echo Link 会话已关闭'));
    final write = (_presenceWrites ?? Future<void>.value()).then((_) async {
      if (_closed) return;
      if (title != null) _presenceMayBeVisible = true;
      await _putPhonePresence(
        title == null
            ? null
            : {
                'title': title,
                'artist': artist,
                if (album != null && album.isNotEmpty) 'album': album,
                'durationMs': ?durationMs,
                'positionMs': ?positionMs,
                'playbackRate': ?playbackRate,
              },
      );
      _presenceMayBeVisible = title != null;
    });
    _presenceWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<void> _putPhonePresence(Map<String, Object>? track) async {
    final auth = await _transport.authorize();
    final version = auth == LinkAuthorization.paired ? 2 : 1;
    await _transport.json(
      'PUT',
      '/echo-link/v$version/phone-presence',
      allowNoContent: true,
      body: {'publicationId': _publicationId, 'track': track},
    );
  }

  late final catalog = LinkCatalog(_transport);
  late final outputs = LinkOutputs(
    _transport,
    () => !_closed && _device?.canControlOutput == true,
  );
  late final plugins = LinkPlugins(
    _transport,
    () => !_closed && _device?.canControlPlugins == true,
  );
  late final collectionSync = LinkCollectionSync(_transport);
  late final transfers = LinkSongTransfers(
    _transport,
    _songStorage,
    () => !_closed && _device?.canUploadLyrics == true,
  );

  Future<LinkDspState> readDsp({Future<void>? abort}) =>
      _requestDsp(abort: abort);

  Future<LinkDspState> editDsp(
    String target,
    LinkDspChange change, {
    Future<void>? abort,
  }) => _requestDsp(
    body: change.toJson(target),
    timeout: change.module == 'src'
        ? LinkTransport.commandTimeout
        : LinkTransport.readTimeout,
    abort: abort,
  );

  Future<LinkDspState> _requestDsp({
    Object? body,
    Future<void>? abort,
    Duration timeout = LinkTransport.readTimeout,
  }) async {
    final device = await _player();
    if (!device.canControlDsp) {
      throw const LinkException('此电脑未开放 DSP 遥控', code: 'dsp_unavailable');
    }
    final json = await _transport.json(
      body == null ? 'GET' : 'PUT',
      '/echo-link/v2/dsp',
      body: body,
      maxBytes: 128 * 1024,
      timeout: timeout,
      abort: abort,
    );
    return LinkDspState.fromJson(json);
  }

  LinkPhoneLibrary? _phoneLibrary;
  LinkPhoneLibrary? get phoneLibrary {
    final host = _phoneLibraryHost;
    if (host == null || _closed) return null;
    return _phoneLibrary ??= LinkPhoneLibrary(
      _transport,
      host,
      _player,
      _companionCommand,
      captureHandoff: () {
        if (_device?.capabilities['guardedPhoneHandoff'] != true) return null;
        final from = _latest;
        if (from == null) {
          throw const LinkException(
            'No playback snapshot',
            code: 'stale_queue',
          );
        }
        return _handoffSnapshot(from);
      },
    );
  }

  RemotePlayback? _latest;
  LinkPlayingMedia? _media;
  LinkPlayingMedia? get playingMedia => _media;
  RemotePlayback? get currentPlayback => _latest;
  LinkDevice? get currentDevice => _device;

  /// Whether a failed status read can be retried without exchanging a pairing link.
  bool get canRetryConnect => _transport.canRetryAuthorization;
  final _retiredEpochs = <String>{};
  LinkDevice? _device;
  Future<LinkDevice>? _connecting;
  bool _closed = false;

  late final _events = StreamController<LinkPlaybackEvent>.broadcast(
    onListen: _startWatching,
    onCancel: _stopWatching,
  );
  Completer<void>? _watchCancellation;

  /// The session owns a single subscription regardless of listener count.
  /// Listening stops when the last subscriber leaves.
  Stream<LinkPlaybackEvent> get events => _events.stream;

  Future<LinkDevice> connect() {
    if (_closed) throw const LinkException('Echo Link 会话已关闭');
    final device = _device;
    if (device != null) return Future.value(device);
    return _connecting ??= _connect().whenComplete(() => _connecting = null);
  }

  Future<LinkDevice> _connect() async {
    final authorization = await _transport.authorize();
    if (target.roleHint != LinkRole.libraryOnly) {
      try {
        await _readPlayer(authorization);
        return _device!;
      } on LinkException catch (error) {
        if (authorization != LinkAuthorization.direct ||
            target.roleHint == LinkRole.player ||
            error.status != 404) {
          rethrow;
        }
      }
    }
    final data = await catalog.device();
    if ((data['capabilities'] as Map?)?['playbackControl'] != false) {
      throw const LinkException('电脑未声明只读曲库能力');
    }
    return _device = _verified(
      LinkDevice.fromJson(data, LinkRole.libraryOnly, authorization),
    );
  }

  LinkDevice _verified(LinkDevice device) {
    if (target.previousOrigin != null &&
        (device.id != target.expectedDeviceId ||
            device.role != target.roleHint)) {
      throw const LinkException('请重新配对此设备', code: 'identity_mismatch');
    }
    return device;
  }

  Future<bool> commitRelocation(bool Function() current) async {
    if (_closed || target.previousOrigin == null || _device == null) {
      return false;
    }
    return _transport.commitRelocation(() => !_closed && current());
  }

  RemotePlayback _accept(RemotePlayback snapshot) {
    final current = _latest;
    if (current != null) {
      if (_retiredEpochs.contains(snapshot.epoch)) return current;
      if (current.epoch case final epoch?
          when snapshot.epoch != null && snapshot.epoch != epoch) {
        _retiredEpochs.add(epoch);
        if (_retiredEpochs.length > 4) {
          _retiredEpochs.remove(_retiredEpochs.first);
        }
      }
      if (snapshot.epoch != null &&
          snapshot.epoch == current.epoch &&
          snapshot.revision != null &&
          current.revision != null &&
          snapshot.revision! <= current.revision!) {
        return current;
      }
      if (snapshot.epoch == null &&
          current.epoch == null &&
          snapshot.observedAt != null &&
          current.observedAt != null &&
          snapshot.observedAt!.isBefore(current.observedAt!)) {
        return current;
      }
    }
    return _setPlayback(snapshot);
  }

  RemotePlayback _setPlayback(RemotePlayback snapshot) {
    final device = _device!;
    if (!_closed && !(_media?.matches(snapshot, device.activeZone) ?? false)) {
      _media?.close();
      _media = snapshot.trackId == null && snapshot.title.isEmpty
          ? null
          : LinkPlayingMedia(
              _transport,
              catalog,
              snapshot,
              device.activeZone,
              paired: device.authorization == LinkAuthorization.paired,
            );
    }
    return _latest = snapshot;
  }

  Future<RemotePlayback> _readPlayer(
    LinkAuthorization authorization, {
    Future<void>? abort,
  }) async {
    final version = authorization == LinkAuthorization.paired ? 2 : 1;
    final json = await _transport.json(
      'GET',
      '/echo-link/v$version/status',
      abort: abort,
    );
    final device = _verified(
      LinkDevice.fromJson(json, LinkRole.player, authorization),
    );
    if (device.activeZone != _transport.activeZone ||
        !device.playbackZones.contains(_transport.activeZone)) {
      throw const LinkException('播放区不可用', code: 'zone_unavailable');
    }
    final snapshot = RemotePlayback.fromStatus(json);
    _device = device;
    if (authorization == LinkAuthorization.legacy) await _transport.remember();
    return _accept(snapshot);
  }

  Future<LinkDevice> _player() async {
    final device = await connect();
    if (!device.canControlPlayback) {
      throw const LinkException(
        '此 ECHO Bridge 只提供曲库访问',
        code: 'library_read_only',
      );
    }
    return device;
  }

  Future<RemotePlayback> selectZone(int zone) async {
    final device = await _player();
    if (!device.playbackZones.contains(zone)) {
      throw const LinkException('播放区不可用', code: 'zone_unavailable');
    }
    if (device.activeZone == zone) return _latest!;
    final version = device.authorization == LinkAuthorization.paired ? 2 : 1;
    final json = await _transport.json(
      'GET',
      '/echo-link/v$version/status',
      query: {'zone': '$zone'},
    );
    final next = _verified(
      LinkDevice.fromJson(json, LinkRole.player, device.authorization),
    );
    if (_closed ||
        next.id != device.id ||
        next.activeZone != zone ||
        !next.playbackZones.contains(zone)) {
      throw const LinkException('播放区不可用', code: 'zone_unavailable');
    }
    final snapshot = RemotePlayback.fromStatus(json);
    _stopWatching();
    _transport.selectZone(zone);
    _retiredEpochs.clear();
    _device = next;
    _setPlayback(snapshot);
    if (_events.hasListener) _startWatching();
    return snapshot;
  }

  @override
  Future<RemotePlayback> read() async {
    final connected = _device != null;
    final device = await _player();
    return connected ? _readPlayer(device.authorization) : _latest!;
  }

  Future<LinkQueuePage> queue({int page = 1}) async {
    final device = await _player();
    final version = device.authorization == LinkAuthorization.paired ? 2 : 1;
    return LinkQueuePage.fromJson(
      await _transport.json(
        'GET',
        '/echo-link/v$version/queue',
        query: {'page': '$page', if (version == 2) 'clamp': '1'},
      ),
    );
  }

  Future<RemotePlayback> _companionCommand(Map<String, dynamic> command) async {
    final zone = _transport.activeZone;
    final device = await _player();
    if (zone != _transport.activeZone) {
      throw const LinkException('Playback zone changed', code: 'zone_changed');
    }
    final json = await _transport.json(
      'POST',
      '/echo-link/v1/playback/command',
      body: command,
      timeout: LinkTransport.commandTimeout,
    );
    final status = device.authorization == LinkAuthorization.paired
        ? await _readPlayer(device.authorization)
        : _accept(RemotePlayback.fromStatus(json));
    // The command may have succeeded just before a second controller changed the selection.
    if (command['handoffFrom'] case final Map expected) {
      final receipt = json['handoffReceipt'];
      if (receipt is! Map ||
          status.epoch != expected['epoch'] ||
          status.currentQueueId == null ||
          status.playbackId == null ||
          receipt['queueId'] != status.currentQueueId ||
          receipt['playbackId'] != status.playbackId) {
        throw const LinkException(
          'Handoff selection changed',
          code: 'stale_queue',
        );
      }
    }
    return status;
  }

  Future<RemotePlayback> _action(
    String action, {
    String? companion,
    Map<String, dynamic> values = const {},
    String? playbackId,
  }) async {
    final device = await _player();
    if (device.authorization != LinkAuthorization.paired) {
      final supported = device.supportsPlaybackAction(action);
      if (companion == null && !supported) {
        throw const LinkException('此操作需要使用 v2 链接配对', code: 'pairing_required');
      }
      return _companionCommand({
        'command': companion ?? action,
        ...values,
        if (device.capabilities['companionPlaybackControls'] == true)
          'playbackId': ?playbackId,
      });
    }
    final requestId = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final ack = await _transport.json(
      'POST',
      '/echo-link/v2/actions/playback',
      body: {
        'requestId': requestId,
        'action': action,
        ...values,
        'playbackId': ?playbackId,
      },
      timeout: LinkTransport.commandTimeout,
    );
    if (ack['ok'] != true || ack['requestId'] != requestId) {
      throw const LinkException('电脑未确认执行播放指令');
    }
    return _readPlayer(device.authorization);
  }

  @override
  Future<RemotePlayback> toggle() =>
      _companionCommand({'command': 'playPause'});

  Future<RemotePlayback> play() => _action('play');
  Future<RemotePlayback> pause() => _action('pause');

  Future<RemotePlayback> pauseHandoff(String playbackId) =>
      _action('pause', companion: 'pause', playbackId: playbackId);
  Future<RemotePlayback> stop() => _action('stop', companion: 'stop');
  Future<RemotePlayback> next() => _action('next', companion: 'next');
  Future<RemotePlayback> previous() =>
      _action('previous', companion: 'previous');

  @override
  Future<RemotePlayback> seek(int milliseconds, {String? playbackId}) =>
      _action(
        'seek',
        companion: 'seekTo',
        values: {'positionMs': milliseconds},
        playbackId: playbackId ?? _latest?.playbackId,
      );

  Future<RemotePlayback> setVolume(double volume) =>
      _action('setVolume', companion: 'setVolume', values: {'volume': volume});

  Future<RemotePlayback> setPlaybackRate(double rate) =>
      _action('setPlaybackRate', values: {'rate': rate});

  Future<RemotePlayback> setPlaybackOrder(LinkPlaybackOrder order) =>
      _action('setPlaybackOrder', values: {'mode': order.wireValue});

  Future<RemotePlayback> setShuffleRule(LinkShuffleRule rule) =>
      _action('setShuffleRule', values: {'rule': rule.wireValue});

  Future<RemotePlayback> playQueueItem(String occurrenceId) =>
      _action('playQueueItem', values: {'queueId': occurrenceId});

  Future<RemotePlayback> removeQueueItem(String occurrenceId) =>
      _action('removeQueueItem', values: {'queueId': occurrenceId});

  Future<RemotePlayback> moveQueueItem(String occurrenceId, int index) =>
      _action(
        'moveQueueItem',
        values: {'queueId': occurrenceId, 'targetIndex': index},
      );

  Future<RemotePlayback> queueTrack(
    String trackId, {
    required bool next,
  }) async {
    if (currentDevice?.canQueueTrack != true) {
      throw const LinkException('此电脑未开放单曲入队');
    }
    return _companionCommand({
      'command': 'queueTrack',
      'output': 'pc',
      'trackId': trackId,
      'next': next,
    });
  }

  Future<RemotePlayback> randomQueue() async {
    if (currentDevice?.canRandomQueue != true) {
      throw const LinkException('此电脑未开放随机队列');
    }
    return _companionCommand({'command': 'randomQueue', 'output': 'pc'});
  }

  Future<RemotePlayback> playTrack(String trackId) => _companionCommand({
    'command': 'playTrack',
    'output': 'pc',
    'trackId': trackId,
  });

  Future<RemotePlayback> playAlbum(String albumId, {String? startTrackId}) =>
      _companionCommand({
        'command': 'playAlbum',
        'output': 'pc',
        'albumId': albumId,
        'startTrackId': ?startTrackId,
      });

  /// One guarded playback command. The PC owns further reads and playback.
  Future<RemotePlayback> playCatalog({
    required LinkCatalogEntry track,
    required LinkCatalogKind kind,
    required int page,
    String query = '',
    String? filters,
    String? sort,
    LinkCatalogParent? parentKind,
    String? parentId,
  }) {
    if (currentDevice?.capabilities['catalogPlayback'] != true ||
        filters != null &&
            currentDevice?.capabilities['catalogPlaybackFilters'] != true ||
        currentDevice?.canControlPlayback != true) {
      throw const LinkException('Catalog playback is unavailable');
    }
    return _companionCommand({
      'command': 'playCatalog',
      'output': 'pc',
      'trackId': track.id,
      'playlistItemId': ?track.playlistItemId,
      'kind': kind.name,
      'filters': ?filters,
      'page': page,
      if (query.isNotEmpty) 'q': query,
      'sort': ?sort,
      'parentKind': ?parentKind?.name,
      'parentId': ?parentId,
    });
  }

  Map<String, Object?> _handoffSnapshot(RemotePlayback from) {
    if (from.epoch == null ||
        from.queueRevision == null ||
        currentDevice?.capabilities['guardedQueueHandoff'] != true) {
      throw const LinkException(
        'Missing handoff snapshot',
        code: 'stale_queue',
      );
    }
    return {
      'epoch': from.epoch,
      'revision': from.queueRevision,
      'currentQueueId': from.currentQueueId,
      'playbackId': ?from.playbackId,
      'playing': from.playing,
    };
  }

  Future<RemotePlayback> resumeQueueItem(
    String occurrenceId,
    RemotePlayback handoffFrom,
    int positionMs,
  ) => _companionCommand({
    'command': 'playQueueItem',
    'queueId': occurrenceId,
    'positionMs': positionMs,
    'handoffFrom': _handoffSnapshot(handoffFrom),
  });

  Future<RemotePlayback> replaceQueue(
    List<String> trackIds, {
    int startIndex = 0,
    int? positionMs,
    RemotePlayback? handoffFrom,
  }) {
    final guarded =
        handoffFrom != null &&
        currentDevice?.capabilities['guardedQueueHandoff'] == true;
    if (guarded &&
        (handoffFrom.epoch == null ||
            handoffFrom.queueRevision == null ||
            positionMs == null)) {
      throw const LinkException(
        'Missing handoff snapshot',
        code: 'stale_queue',
      );
    }
    return _companionCommand({
      'command': 'queueReplace',
      'output': 'pc',
      'trackIds': List<String>.of(trackIds),
      'startIndex': startIndex,
      'positionMs': ?positionMs,
      if (guarded) 'handoffFrom': _handoffSnapshot(handoffFrom),
    });
  }

  Future<RemotePlayback> handoffToPc(String trackId, int positionMs) =>
      _companionCommand({
        'command': 'handoff',
        'target': 'pc',
        'trackId': trackId,
        'positionMs': positionMs,
      });

  void _startWatching() {
    if (_closed) return;
    final cancellation = _watchCancellation = Completer<void>();
    unawaited(_watch(cancellation));
  }

  void _stopWatching() {
    _watchCancellation?.complete();
    _watchCancellation = null;
  }

  Future<void> _watch(Completer<void> cancellation) async {
    var delay = 1;
    while (!cancellation.isCompleted) {
      try {
        final device = await _player();
        if (cancellation.isCompleted) return;
        if (device.authorization == LinkAuthorization.paired) {
          await for (final event in linkEvents(
            _transport,
            device.name,
            cancellation.future,
          )) {
            if (cancellation.isCompleted) return;
            final snapshot = _accept(event.playback);
            _events.add(
              LinkPlaybackEvent(
                event.type,
                snapshot,
                playlistScope: event.playlistScope,
              ),
            );
            delay = 1;
          }
          if (cancellation.isCompleted) return;
          // A normal EOF also requires a new (single-use) ticket.
          final playback = await _readPlayer(
            device.authorization,
            abort: cancellation.future,
          );
          if (cancellation.isCompleted) return;
          _events.add(LinkPlaybackEvent('snapshot', playback));
        } else {
          final playback = await _readPlayer(
            device.authorization,
            abort: cancellation.future,
          );
          if (cancellation.isCompleted) return;
          _events.add(LinkPlaybackEvent('snapshot', playback));
          delay = 2;
        }
      } catch (error) {
        if (cancellation.isCompleted) return;
        final problem = error is LinkException
            ? error
            : const LinkException('Echo Link 状态连接中断');
        _events.addError(problem);
        if ((problem.authorizationRejected &&
                problem.code != 'invalid_or_expired_event_ticket') ||
            problem.code == 'library_read_only') {
          return;
        }
        delay = min(delay * 2, 8);
      }
      final wake = Completer<void>();
      final timer = Timer(Duration(seconds: delay), wake.complete);
      await Future.any([wake.future, cancellation.future]);
      timer.cancel();
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _media?.close();
    _media = null;
    transfers.close();
    _stopWatching();
    unawaited(_events.close());
    final sharing = _phoneLibrary;
    final presence = _presenceWrites;
    if (sharing == null && presence == null) {
      _transport.close();
      return;
    }
    unawaited(
      Future.wait([
        if (sharing != null) sharing.close(),
        if (presence != null)
          presence.then((_) async {
            if (!_presenceMayBeVisible) return;
            try {
              await _putPhonePresence(null);
            } on Exception {
              // An unreachable computer expires the publication.
            }
          }),
      ]).whenComplete(_transport.close),
    );
  }
}
