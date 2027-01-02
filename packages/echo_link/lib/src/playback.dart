class RemotePlayback {
  const RemotePlayback({
    required this.device,
    required this.title,
    required this.artist,
    required this.playing,
    required this.positionMs,
    required this.durationMs,
    this.trackId,
    this.album,
    this.artworkId,
    this.nextTrack,
    this.codec,
    this.sampleRate,
    this.bitDepth,
    this.bitrate,
    this.playbackId,
    this.epoch,
    this.revision,
    this.observedAt,
    this.playlistRevision,
    this.queueRevision,
    this.currentQueueId,
    this.queueTotal,
    this.state,
    this.canPrevious = false,
    this.canNext = false,
    this.volume,
    this.volumeControlEnabled = false,
    this.volumeLockedReason,
    this.playbackOrder,
    this.shuffleRule,
    this.playbackRate = 1,
    this.outputMode,
    this.outputDeviceName,
    this.outputSelectionId,
    this.outputTarget,
    this.outputErrorCode,
  });
  final String device, title, artist;
  final bool playing;
  final int positionMs, durationMs;
  final String? trackId, playbackId, epoch, currentQueueId, state;
  final String? codec;
  final String? album, artworkId, nextTrack;
  final int? sampleRate, bitDepth, bitrate;
  final int? revision, playlistRevision, queueRevision, queueTotal;
  final DateTime? observedAt;
  final bool canPrevious, canNext, volumeControlEnabled;
  final String? volumeLockedReason, playbackOrder, outputMode, outputDeviceName;
  final LinkShuffleRule? shuffleRule;
  final String? outputErrorCode, outputSelectionId, outputTarget;
  final double? volume;
  final double playbackRate;

  factory RemotePlayback.fromStatus(Map<String, dynamic> json) {
    if (json case {
      'device': {'name': String name},
      'playback': Map<String, dynamic> playback,
    }) {
      return RemotePlayback.fromSnapshot(name, playback);
    }
    throw const FormatException('电脑返回了无法识别的播放状态');
  }

  factory RemotePlayback.fromSnapshot(
    String device,
    Map<String, dynamic> json,
  ) {
    if (json case {
      'state': String state,
      'positionMs': num position,
      'durationMs': num duration,
    }) {
      final track = json['track'];
      final queue = json['queue'];
      final output = json['output'];
      return RemotePlayback(
        device: device,
        playing: state == 'playing',
        title: track is Map ? track['title'] as String? ?? '' : '',
        artist: track is Map ? track['artist'] as String? ?? '' : '',
        positionMs: position.round(),
        durationMs: duration.round(),
        state: state,
        trackId: track is Map ? track['id'] as String? : null,
        album: track is Map ? track['album'] as String? : null,
        artworkId: track is Map ? _artworkId(track['artworkUrl']) : null,
        nextTrack: switch (json['nextTrack']) {
          final String title when title.isNotEmpty => title,
          _ => null,
        },
        codec: track is Map ? track['codec'] as String? : null,
        sampleRate: track is Map
            ? (track['sampleRate'] as num?)?.round()
            : null,
        bitDepth: track is Map ? (track['bitDepth'] as num?)?.round() : null,
        bitrate: track is Map ? (track['bitrate'] as num?)?.round() : null,
        playbackId: json['playbackId'] as String?,
        epoch: json['epoch'] as String?,
        revision: json['revision'] as int?,
        observedAt: switch (json) {
          {'observedAt': String at} => DateTime.tryParse(at),
          {'updatedAtEpochMs': int at} => DateTime.fromMillisecondsSinceEpoch(
            at,
            isUtc: true,
          ),
          _ => null,
        },
        playlistRevision: json['playlistRevision'] as int?,
        queueRevision: queue is Map ? queue['revision'] as int? : null,
        currentQueueId: queue is Map
            ? queue['currentQueueId'] as String?
            : null,
        queueTotal: queue is Map ? queue['total'] as int? : null,
        canPrevious: json['canPrevious'] == true,
        canNext: json['canNext'] == true,
        volume: (json['volume'] as num?)?.toDouble(),
        volumeControlEnabled: json['volumeControlEnabled'] == true,
        volumeLockedReason: json['volumeLockedReason'] as String?,
        playbackOrder: json['playbackOrder'] as String?,
        shuffleRule: LinkShuffleRule.values
            .where((rule) => rule.wireValue == json['shuffleRule'])
            .firstOrNull,
        playbackRate: (json['playbackRate'] as num?)?.toDouble() ?? 1,
        outputMode: output is Map
            ? output['mode'] as String?
            : json['outputMode'] as String?,
        outputErrorCode: output is Map ? output['errorCode'] as String? : null,
        outputSelectionId: output is Map ? output['selectedId'] as String? : null,
        outputTarget: output is Map ? output['target'] as String? : null,
        outputDeviceName: output is Map
            ? output['deviceName'] as String?
            : null,
      );
    }
    throw const FormatException('电脑返回了无法识别的播放状态');
  }
}

// Only keep the opaque grant. The advertised host can differ from the
// connected origin and must never receive an authenticated request.
String? _artworkId(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.hasQuery || uri.hasFragment) return null;
  return RegExp(r'^/echo-link/v1/artwork/([A-Za-z0-9_-]{1,128})$')
      .firstMatch(uri.path)?.group(1);
}

enum LinkPlaybackOrder {
  sequential('sequential'),
  shuffle('shuffle'),
  repeatOne('repeat-one'),
  repeatAll('repeat-all'),
  shuffleRepeatOne('shuffle-repeat-one'),
  shuffleRepeatAll('shuffle-repeat-all'),
  smartRadio('smart-radio');

  const LinkPlaybackOrder(this.wireValue);
  final String wireValue;
}

enum LinkShuffleRule {
  complete('complete'),
  allowRepeats('allow-repeats'),
  avoidRecent('avoid-recent'),
  avoidRecent100('avoid-recent-100');

  const LinkShuffleRule(this.wireValue);
  final String wireValue;
}

class LinkQueueItem {
  LinkQueueItem.fromJson(Map<String, dynamic> json, int offset)
    : occurrenceId = json['queueId'] as String,
      trackId = (json['trackId'] ?? json['id']) as String,
      index = json['queueIndex'] as int? ?? offset,
      title = json['title'] as String,
      artist = json['artist'] as String,
      durationMs = json['durationMs'] as int;

  final String occurrenceId, trackId, title, artist;
  final int index, durationMs;
}

class LinkQueuePage {
  LinkQueuePage.fromJson(Map<String, dynamic> json)
    : revision = json['revision'] as int,
      currentIndex = json['currentIndex'] as int?,
      currentOccurrenceId = json['currentQueueId'] as String?,
      page = json['page'] as int,
      pageSize = json['pageSize'] as int,
      total = json['total'] as int,
      items = List.unmodifiable(
        (json['items'] as List).cast<Map<String, dynamic>>().indexed.map(
          (row) => LinkQueueItem.fromJson(
            row.$2,
            (json['queueOffset'] as int? ??
                    ((json['page'] as int) - 1) * (json['pageSize'] as int)) +
                row.$1,
          ),
        ),
      );

  final int revision, page, pageSize, total;
  final int? currentIndex;
  final String? currentOccurrenceId;
  final List<LinkQueueItem> items;

  int? get currentPage {
    final index = currentIndex;
    if (index == null || index < 0 || index >= total || pageSize <= 0) {
      return null;
    }
    return index ~/ pageSize + 1;
  }

  /// targetIndex is measured after removing the original occurrence.
  int? nextPosition(int index) {
    final current = currentIndex;
    if (currentPage == null || current == null || index == current) return null;
    return index < current ? current : current + 1;
  }
}

abstract interface class RemoteSession {
  Future<RemotePlayback> read();
  Future<RemotePlayback> toggle();
  Future<RemotePlayback> seek(int milliseconds);
  void close();
}
