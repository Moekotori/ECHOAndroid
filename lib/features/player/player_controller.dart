import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_cover.dart';
import '../library/track.dart';

/// 本机播放状态：当前曲目、队列、播放/暂停与时间锚点。
///
/// 进度由锚点加本地时钟推算，界面逐帧读取 [position]，不靠高频通知。
/// Android 由原生会话校准锚点，样例模式在本地推进。
class PlayerController extends ChangeNotifier {
  PlayerController({
    String? output,
    LocalPlayback? playback,
    List<Track> sampleLibrary = const [],
    this.onExclusiveChanged,
    this.onLocalPlay,
    this.outputSelection,
  }) : _sampleOutput = output,
       _sampleLibrary = sampleLibrary,
       _playback = playback {
    _subscription = playback?.state.listen(_apply, onError: _reportFailure);
  }

  final String? _sampleOutput;
  final List<Track> _sampleLibrary;
  final LocalPlayback? _playback;
  final ValueChanged<bool>? onExclusiveChanged;

  /// 只有主动点播才切换控制目标，队列自然换曲和后台回执不抢遥控。
  final VoidCallback? onLocalPlay;

  /// Identifies a user-selected output independently of playback state updates.
  final Object? Function()? outputSelection;
  bool? _reportedExclusive;
  StreamSubscription<LocalPlaybackSnapshot>? _subscription;
  LocalPlaybackSnapshot _native = const LocalPlaybackSnapshot();
  Map<String, Track> _requestedTracks = const {};
  Map<(String, String), CoverArt> _linkCovers = const {};
  bool _disposed = false;
  int _command = 0;
  int _lyricsRevision = 0;
  _PlaybackFailure? _commandError;

  bool get isNative => _playback != null;

  /// Only tracks served by the phone library can be edited or shared by ID.
  bool get isLocalLibraryTrack {
    final id = track?.id;
    return id != null &&
        !isRadio &&
        !isPodcast &&
        _native.linkTrackId == null &&
        _native.navidromeSong == null &&
        !PluginSourceMedia.isPluginTrack(id) &&
        !id.startsWith('cloud:') &&
        !id.startsWith('incoming:');
  }

  bool get exclusive => _native.exclusive;

  /// 刚点暂停时不再显示缓冲，让播放键立刻落到「播放」。
  bool get buffering => _pendingPlaying == false ? false : _native.buffering;
  bool get ended => _native.ended;
  bool get isRadio => _track?.id.startsWith('radio:') ?? false;
  int get lyricsRevision => _lyricsRevision;

  void refreshLyrics(String trackId) {
    if (_disposed || _track?.id != trackId) return;
    _lyricsRevision++;
    notifyListeners();
  }

  /// 页面直接交给原生播放的电台：先登记显示用的曲目（封面、副标题），原生状态回来时沿用它。
  void expectBroadcast(Track track) {
    if (_disposed) return;
    _requestedTracks = {..._requestedTracks, track.id: track};
    final current = _track;
    if (current?.id != track.id) return;
    // 已在播（例如启动时恢复）：没有直播曲名时整条换上；有直播曲名时保留文字，只换封面。
    _track = current!.title.trim() == track.title.trim()
        ? track
        : Track(
            id: current.id,
            title: current.title,
            artist: current.artist,
            album: current.album,
            duration: current.duration,
            quality: current.quality,
            cover: track.cover,
            indexKey: current.indexKey,
          );
    notifyListeners();
  }

  bool get isPodcast => _track?.id.startsWith('podcast:') ?? false;
  bool get hasNext => switch ((isNative, _mode)) {
    (true, _) => _native.hasNext,
    (false, PlayMode.shuffle) => shuffledNext != null,
    _ => _queue.length > 1,
  };
  bool get hasPrevious => switch ((isNative, _mode)) {
    (true, _) => _native.hasPrevious,
    (false, PlayMode.shuffle) => _samplePrevious != null,
    _ => _queue.length > 1,
  };
  LocalAudioOutput get audioOutput => _native.output;

  /// 真实播放走系统默认输出，没有需要特别标出的输出设备。
  bool get onSystemOutput => isNative && audioOutput == LocalAudioOutput.system;

  /// 声音正从蓝牙设备出来。USB 独占接管输出时原生层报 `usb`；样例模式没有真实输出。
  bool get onBluetoothOutput =>
      isNative && _native.audioRouteKind == 'bluetooth';
  LocalPlaybackSnapshot get nativeState => _native;
  bool get hasError => _commandError != null || _native.error != null;
  bool get canRetryCloud =>
      _native.error?.startsWith('cloudPlayback') == true &&
      _native.trackId != null &&
      _native.queueIndex != null;

  void retryCloudPlayback() {
    if (!canRetryCloud) return;
    final state = _native;
    unawaited(
      _run(
        () => LocalPlayback.retryCloudPlayback(
          trackId: state.trackId!,
          index: state.queueIndex!,
          revision: state.queueRevision,
        ),
      ),
    );
  }

  String? errorLabel(AppLocalizations l10n) {
    return switch (_commandError) {
      _PlaybackFailure.trackMissing => l10n.localTrackRemoved,
      _PlaybackFailure.sleepTimerNeedsTrack => l10n.sleepTimerNeedsTrack,
      _PlaybackFailure.serviceUnavailable => l10n.localPlaybackUnavailable,
      null => switch (_native.error) {
        'cloudPlaybackNetwork' => l10n.cloudNetworkError,
        'cloudPlaybackAuthorization' => l10n.cloudAccessDenied,
        'cloudPlaybackMissing' => l10n.cloudTrackMissing,
        'cloudPlaybackUnavailable' => l10n.cloudUnavailable,
        final details? => switch (audioOutput) {
          LocalAudioOutput.usbDisconnected => l10n.connectUsbAndRetry,
          LocalAudioOutput.usbPermissionRequired ||
          LocalAudioOutput.usbPermissionPending => l10n.grantUsbAndRetry,
          _ when exclusive => l10n.usbPlaybackError(details),
          _ => l10n.playbackError(details),
        },
        null => null,
      },
    };
  }

  String outputLabel(AppLocalizations l10n) => !isNative
      ? _sampleOutput ?? l10n.phoneSpeaker
      : switch (audioOutput) {
          LocalAudioOutput.system => l10n.systemOutput,
          LocalAudioOutput.usbDisconnected => l10n.waitingForUsb,
          LocalAudioOutput.usbPermissionRequired => l10n.usbPermissionRequired,
          LocalAudioOutput.usbPermissionPending => l10n.usbPermissionPending,
          LocalAudioOutput.usbReady => l10n.usbExclusiveReady,
          LocalAudioOutput.usbExclusive => l10n.usbExclusive,
          LocalAudioOutput.bitPerfect => switch (_native.dsdMode) {
            LocalDsdMode.native => 'USB ${l10n.nativeDsd}',
            LocalDsdMode.dop => 'USB DoP',
            _ => 'USB Bit-Perfect',
          },
        };

  Track? _track;
  List<Track> _queue = const [];
  int _sampleIndex = -1;
  int get sampleQueueIndex => _sampleIndex;
  bool _playing = false;
  int _anchorMs = 0;
  final _clock = Stopwatch();
  Timer? _end;

  Track? get track => _track;

  /// Sample playback owns this list. Native queue consumers read Media3 snapshots.
  List<Track> get sampleQueue => _queue;

  /// 重新打开队列仍保持编辑锁。播放和切歌不受影响。
  bool queueEditsLocked = false;

  String? previewTitle({required bool forward}) {
    if (forward ? !hasNext : !hasPrevious) return null;
    if (isNative) {
      if (!forward) return _native.previousTitle;
      if (_mode == PlayMode.shuffle) return _native.shuffledNext?.title;
      return _native.nextTitle ?? _native.upcoming.firstOrNull?.title;
    }
    if (_mode == PlayMode.shuffle) {
      return forward ? shuffledNext?.title : _samplePrevious?.title;
    }
    if (_queue.isEmpty) return null;
    return _queue[(_sampleIndex + (forward ? 1 : -1)) % _queue.length].title;
  }

  Track? get _samplePrevious {
    final heard = _sampleHistory.reversed.where((t) => t != _track).firstOrNull;
    if (heard != null) return heard;
    final fallback = _samplePlannedNext ??= _pickSampleShuffle();
    return fallback != _track ? fallback : null;
  }

  Track? get shuffledNext {
    if (_mode != PlayMode.shuffle) return null;
    if (!isNative) {
      return _sampleNextUp.firstOrNull ??
          (_samplePlannedNext ??= _pickSampleShuffle());
    }
    final next = _native.shuffledNext;
    if (next == null) return null;
    return _requestedTracks[next.id] ??
        Track(
          id: next.id,
          title: next.title ?? '',
          artist: next.artist ?? '',
          album: next.album ?? '',
          duration: next.duration,
          quality: const AudioQuality.lossless(''),
          cover: CoverArt(next.id.hashCode),
          indexKey: '#',
        );
  }

  /// 播放方式。原生播放由 Android 服务调度。
  PlayMode get playMode => _mode;

  /// 样例模式没有原生快照，同样提供本地智能电台，让模式轮换和选单完整。
  bool get supportsSmartRadio => !isNative || _native.smartRadioSupported;
  PlayMode get nextPlayMode =>
      _mode.next == PlayMode.smartRadio && !supportsSmartRadio
      ? PlayMode.sequential
      : _mode.next;
  PlayMode _mode = PlayMode.loopAll;

  /// 刚点选、原生服务还没确认的方式。服务逐项写入重复、随机和智能电台，
  /// 中途发出的状态会短暂读成别的方式；确认前沿用点选值，图标不来回跳。
  PlayMode? _pendingMode;
  Timer? _pendingModeTimer;

  /// 最近一次从原生状态读出的方式，用于确认超时或命令失败时回退。
  PlayMode? _reportedMode;

  set playMode(PlayMode mode) {
    if (mode == _mode || (mode == PlayMode.smartRadio && !supportsSmartRadio)) {
      return;
    }
    _mode = mode;
    _samplePlannedNext = null;
    if (_playback case final playback?) {
      _pendingMode = mode;
      _pendingModeTimer?.cancel();
      _pendingModeTimer = Timer(const Duration(milliseconds: 1500), () {
        _settlePendingMode(_reportedMode);
      });
      unawaited(
        _run(() async {
          try {
            await _sendMode(playback);
          } catch (_) {
            if (_pendingMode == mode) _settlePendingMode(_reportedMode);
            rethrow;
          }
        }),
      );
    }
    notifyListeners();
  }

  void _settlePendingMode(PlayMode? fallback) {
    _pendingModeTimer?.cancel();
    _pendingModeTimer = null;
    _pendingMode = null;
    if (_disposed || fallback == null || fallback == _mode) return;
    _mode = fallback;
    _samplePlannedNext = null;
    notifyListeners();
  }

  var _sampleRule = (rule: LocalShuffleRule.avoidRecent, recentCount: 25);
  final _sampleHistory = <Track>[];
  final _sampleNextUp = <Track>[];
  Track? _samplePlannedNext;

  void setSampleShuffleRule(LocalShuffleRule rule, int recentCount) {
    final next = (rule: rule, recentCount: recentCount);
    if (next == _sampleRule) return;
    _sampleRule = next;
    _samplePlannedNext = null;
    notifyListeners();
  }

  Future<void> _sendMode(LocalPlayback playback) => playback.setPlayMode(
    repeat: switch (_mode) {
      PlayMode.sequential || PlayMode.smartRadio => LocalRepeatMode.off,
      PlayMode.loopOne => LocalRepeatMode.one,
      PlayMode.loopAll || PlayMode.shuffle => LocalRepeatMode.all,
    },
    shuffle: _mode == PlayMode.shuffle,
    smartRadio: _mode == PlayMode.smartRadio,
  );

  /// 播放键显示的状态。原生服务确认前（播放/暂停渐变期间尤其明显）先按点击
  /// 意图显示，按键即时翻转；进度时钟仍只跟随原生快照。
  bool get playing => _pendingPlaying ?? _playing;

  /// 刚点播放/暂停、原生服务还没确认的目标状态。
  bool? _pendingPlaying;
  Timer? _pendingPlayingTimer;

  void _settlePendingPlaying() {
    _pendingPlayingTimer?.cancel();
    _pendingPlayingTimer = null;
    if (_pendingPlaying == null) return;
    final changed = _pendingPlaying != _playing;
    _pendingPlaying = null;
    if (changed && !_disposed) notifyListeners();
  }

  double _sampleSpeed = 1;
  bool _sampleNightcore = false;
  double get speed => isNative ? _native.speed : _sampleSpeed;
  bool get nightcore => isNative ? _native.nightcore : _sampleNightcore;

  void setPlaybackSpeed(double rate, {required bool nightcore}) {
    if (!rate.isFinite || _native.speedLocked) return;
    final next = (rate.clamp(0.5, 2.0) * 20).round() / 20;
    if (_playback case final playback?) {
      unawaited(
        _run(() => playback.setPlaybackSpeed(next, nightcore: nightcore)),
      );
      return;
    }
    if (_sampleSpeed == next && _sampleNightcore == nightcore) return;
    if (_sampleSpeed != next) {
      _anchorMs = position.inMilliseconds;
      _clock.reset();
      _sampleSpeed = next;
      if (_playing) _scheduleEnd();
    }
    _sampleNightcore = nightcore;
    notifyListeners();
  }

  Duration get duration => _native.duration > Duration.zero
      ? _native.duration
      : _track?.duration ?? Duration.zero;

  Duration get position {
    final t = _track;
    if (t == null) return Duration.zero;
    final elapsed = _playing ? (_clock.elapsedMilliseconds * speed).round() : 0;
    final ms = _anchorMs + elapsed;
    final total = duration.inMilliseconds;
    return Duration(
      milliseconds: total > 0 ? ms.clamp(0, total) : math.max(0, ms),
    );
  }

  double get progress {
    final total = duration.inMilliseconds;
    return total > 0 ? position.inMilliseconds / total : 0;
  }

  void play(
    Track track, {
    List<Track>? queue,
    int? startIndex,
    Duration from = Duration.zero,
    Map<String, Object?>? continuation,
  }) {
    final tracks = queue != null && queue.contains(track) ? queue : [track];
    final sameObject = tracks.indexWhere((item) => identical(item, track));
    final selected =
        startIndex != null &&
            startIndex >= 0 &&
            startIndex < tracks.length &&
            tracks[startIndex] == track
        ? startIndex
        : sameObject >= 0
        ? sameObject
        : tracks.indexOf(track);
    final playback = _playback;
    if (playback != null) {
      if (track.id.startsWith('cloud:')) {
        final occurrence = queue == null
            ? null
            : tracks.take(selected).where((row) => row.id == track.id).length;
        unawaited(
          _run(
            () => playback.playQueued(
              track.id,
              occurrence: occurrence,
              from: from,
            ),
            selectPhone: true,
          ),
        );
        return;
      }
      // Album details supply up to 1,000 ordered IDs. Query-backed pages already
      // include their own window and the cursor for its exact end.
      final limit = LocalPlayback.localQueueLimit ?? tracks.length;
      final start = tracks.length > limit ? math.max(0, selected - 50) : 0;
      final window = tracks.skip(start).take(limit).toList();
      _requestedTracks = {for (final item in window) item.id: item};
      unawaited(
        _run(
          () => playback.play(
            track.id,
            trackIds: window.map((item) => item.id).toList(),
            startIndex: selected - start,
            continuation: continuation,
            from: from,
          ),
          selectPhone: true,
        ),
      );
      return;
    }
    onLocalPlay?.call();
    _sampleNextUp.clear();
    _samplePlannedNext = null;
    _queue = tracks;
    _startSample(track, from: from, index: selected);
  }

  void playCloud(
    String sourceId,
    Track track,
    Map<Track, CloudEntry> tracks, {
    Duration from = Duration.zero,
  }) => playCloudEntries(
    sourceId,
    [for (final entry in tracks.entries) (entry.key, entry.value)],
    tracks.keys.toList().indexOf(track),
    from: from,
  );

  void playCloudEntries(
    String sourceId,
    List<(Track, CloudEntry)> tracks,
    int index, {
    Duration from = Duration.zero,
    bool entireQueue = false,
    Map<String, Object?>? continuation,
  }) {
    if (index < 0 || index >= tracks.length) return;
    final playback = _playback;
    if (playback == null) {
      play(
        tracks[index].$1,
        queue: [for (final row in tracks) row.$1],
        startIndex: index,
        from: from,
      );
      return;
    }
    final offset = entireQueue ? 0 : math.max(0, index - 50);
    final window = entireQueue
        ? tracks
        : tracks.skip(offset).take(200).toList();
    _requestedTracks = {for (final row in window) row.$1.id: row.$1};
    unawaited(
      _run(
        () => playback.playCloud(
          sourceId,
          [for (final row in window) row.$2],
          index: index - offset,
          from: from,
          continuation: continuation,
        ),
        selectPhone: true,
      ),
    );
  }

  void _startSample(
    Track track, {
    Duration from = Duration.zero,
    bool rememberPrevious = true,
    int? index,
  }) {
    if (_track case final previous?
        when rememberPrevious && previous != track) {
      _sampleHistory.add(previous);
      if (_sampleHistory.length > 100) _sampleHistory.removeAt(0);
    }
    final manuallyQueued = _sampleNextUp.remove(track);
    if (!manuallyQueued || _samplePlannedNext == track) {
      _samplePlannedNext = null;
    }
    _sampleIndex = index ?? _queue.indexOf(track);
    _track = track;
    _anchorMs = from.inMilliseconds;
    _clock
      ..reset()
      ..start();
    _playing = true;
    _scheduleEnd();
    notifyListeners();
  }

  /// 把 [track] 排到当前曲目之后（[next]）或队尾。没有在播时只装入、不开播。
  void enqueue(Track track, {required bool next}) {
    final idle = _track == null || isRadio || isPodcast;
    if (!idle && track == _track) return;
    if (_playback case final playback?) {
      _requestedTracks = {if (!idle) ..._requestedTracks, track.id: track};
      unawaited(_run(() => playback.enqueue(track.id, next: next)));
      notifyListeners();
      return;
    }
    if (idle) {
      _track = track;
      _queue = [track];
      _sampleIndex = 0;
      _anchorMs = 0;
      _clock.reset();
      _playing = false;
      notifyListeners();
      return;
    }
    _sampleNextUp.remove(track);
    if (next) _sampleNextUp.insert(0, track);
    final q = [..._queue];
    final removed = q.indexOf(track);
    if (removed >= 0) {
      q.removeAt(removed);
      if (removed < _sampleIndex) _sampleIndex--;
    }
    next ? q.insert(_sampleIndex + 1, track) : q.add(track);
    _queue = q;
    notifyListeners();
  }

  /// Explicit phone actions outside the normal play queue, such as a radio or a bookmark.
  Future<void> startLocal(Future<void> Function() play) async {
    final request = ++_command;
    final selection = outputSelection?.call();
    _clearCommandError();
    await play();
    _selectAfterSuccess(request, selection);
  }

  void toggle({bool selectPhone = false}) {
    if (_playback case final playback?) {
      // While buffering, the engine already intends to play. Resolve the
      // action here so a late native state change cannot reverse a tap.
      final target = !(_pendingPlaying ?? (_playing || _native.buffering));
      _pendingPlaying = target;
      _pendingPlayingTimer?.cancel();
      _pendingPlayingTimer = Timer(
        const Duration(milliseconds: 1500),
        _settlePendingPlaying,
      );
      notifyListeners();
      unawaited(
        _run(() async {
          try {
            await playback.toggle(play: target);
          } catch (_) {
            if (_pendingPlaying == target) _settlePendingPlaying();
            rethrow;
          }
        }, selectPhone: selectPhone),
      );
      return;
    }
    if (_track == null) return;
    if (selectPhone) onLocalPlay?.call();
    if (_playing) {
      _anchorMs = position.inMilliseconds;
      _clock
        ..stop()
        ..reset();
      _playing = false;
      _end?.cancel();
    } else {
      _clock
        ..reset()
        ..start();
      _playing = true;
      _scheduleEnd();
    }
    notifyListeners();
  }

  void seek(Duration position) {
    if (isRadio) return;
    if (_playback case final playback?) {
      unawaited(_run(() => playback.seek(position)));
      return;
    }
    if (_track == null) return;
    _anchorMs = position.inMilliseconds;
    _clock.reset();
    if (_playing) _scheduleEnd();
    notifyListeners();
  }

  Future<void> playLinkTrack(
    LocalLinkTrack track, {
    required Duration from,
  }) async {
    final playback = _playback;
    if (playback == null) throw StateError('Local playback is unavailable');
    await startLocal(() => playback.playLinkTrack(track, from: from));
  }

  void rememberLinkCovers(String source, Map<String, CoverArt> covers) {
    if (_disposed || covers.isEmpty) return;
    final recent = {..._linkCovers};
    for (final entry in covers.entries) {
      recent[(source, entry.key)] = entry.value;
    }
    while (recent.length > 128) {
      recent.remove(recent.keys.first);
    }
    _linkCovers = recent;
  }

  Future<void> playLinkQueue(
    List<LocalLinkTrack> tracks, {
    Map<String, CoverArt> covers = const {},
    Map<String, Object?>? continuation,
  }) async {
    final playback = _playback;
    if (playback == null) throw StateError('Local playback is unavailable');
    final previous = _linkCovers;
    final requested = _linkCovers = {
      for (final track in tracks)
        (track.sourceKey, track.trackId): ?covers[track.trackId],
    };
    try {
      await startLocal(
        () => playback.playLinkQueue(tracks, continuation: continuation),
      );
    } on Object {
      if (identical(_linkCovers, requested)) _linkCovers = previous;
      rethrow;
    }
  }

  void previous() {
    if (_playback case final playback?) {
      unawaited(_run(playback.previous));
    } else {
      _step(-1);
    }
  }

  void next() {
    if (_playback case final playback?) {
      unawaited(_run(playback.next));
    } else {
      _step(1);
    }
  }

  /// 样例模式在内存队列里循环换曲。
  void _step(int delta) {
    final q = _queue, t = _track;
    if (t == null) return;
    if (_mode == PlayMode.shuffle) {
      if (delta > 0) {
        if (shuffledNext case final next?) _startSample(next);
      } else if (_samplePrevious case final previous?) {
        final at = _sampleHistory.lastIndexOf(previous);
        if (at >= 0) _sampleHistory.removeRange(at, _sampleHistory.length);
        _startSample(previous, rememberPrevious: false);
      }
      return;
    }
    if (q.length < 2) return;
    final next = (_sampleIndex + delta) % q.length;
    _startSample(q[next], index: next);
  }

  final _random = math.Random();

  Track? _pickSampleShuffle() {
    final current = _track;
    if (current == null) return null;
    final complete = _sampleRule.rule == LocalShuffleRule.complete;
    final source = complete && _sampleLibrary.isNotEmpty
        ? _sampleLibrary
        : _queue;
    final eligible = source.where((track) => track != current).toList();
    if (eligible.isEmpty) {
      return complete && source.contains(current) ? current : null;
    }
    final recent = _sampleHistory.reversed
        .take(_sampleRule.recentCount)
        .toList();
    final fresh = eligible.where((track) => !recent.contains(track)).toList();
    if (fresh.isEmpty) {
      final eligibleIds = eligible.toSet();
      return recent.toSet().lastWhere(eligibleIds.contains);
    }
    return fresh[_random.nextInt(fresh.length)];
  }

  void setSleepTimer(int minutes) {
    if (_playback case final playback?) {
      unawaited(_run(() => playback.setSleepTimer(minutes)));
    }
  }

  void setExclusive(bool enabled) {
    if (_playback case final playback?) {
      unawaited(_run(() => playback.setExclusive(enabled)));
    }
  }

  void requestUsbAccess() {
    if (_playback case final playback?) {
      unawaited(_run(playback.requestUsbAccess));
    }
  }

  void _apply(LocalPlaybackSnapshot snapshot) {
    final old = _native;
    final clockJump =
        old.playing &&
        snapshot.playing &&
        (snapshot.position - position).inMilliseconds.abs() >= 1000;
    final oldMode = _mode;
    final reported = snapshot.smartRadio
        ? PlayMode.smartRadio
        : switch (snapshot.repeat) {
            final repeat?
                when snapshot.trackId != null || snapshot.smartRadioSupported =>
              snapshot.shuffle
                  ? PlayMode.shuffle
                  : switch (repeat) {
                      LocalRepeatMode.off => PlayMode.sequential,
                      LocalRepeatMode.all => PlayMode.loopAll,
                      LocalRepeatMode.one => PlayMode.loopOne,
                    },
            _ => null,
          };
    if (reported != null) {
      _reportedMode = reported;
      if (_pendingMode case final pending?) {
        // 等到服务回读出点选的方式才算落定，中间态一律不显示。
        if (reported == pending) {
          _pendingModeTimer?.cancel();
          _pendingModeTimer = null;
          _pendingMode = null;
        }
      } else {
        _mode = reported;
      }
    }
    _native = snapshot;
    if (_reportedExclusive != snapshot.exclusive) {
      _reportedExclusive = snapshot.exclusive;
      onExclusiveChanged?.call(snapshot.exclusive);
    }
    final id = snapshot.trackId;
    final isPluginTrack = id != null && PluginSourceMedia.isPluginTrack(id);
    final requested = _requestedTracks[id];
    final radioTitle = id?.startsWith('radio:') == true ? snapshot.title : null;
    final hasLiveRadioTitle =
        radioTitle != null &&
        radioTitle.isNotEmpty &&
        radioTitle != requested?.title.trim();
    final artworkChanged =
        old.hasArtwork != snapshot.hasArtwork ||
        old.remoteCover != snapshot.remoteCover ||
        old.artworkUrl != snapshot.artworkUrl;
    final sourceMetadataChanged =
        old.sourceMetadataReady != snapshot.sourceMetadataReady ||
        old.localTagNumbers != snapshot.localTagNumbers;
    final textChanged =
        old.title != snapshot.title ||
        old.artist != snapshot.artist ||
        old.album != snapshot.album;
    final previousCover = _track?.cover;
    final linkCover =
        _linkCovers[(snapshot.linkSourceKey, snapshot.linkTrackId)];
    final reuseTrack =
        _track?.id == id &&
        !sourceMetadataChanged &&
        !artworkChanged &&
        !textChanged &&
        old.duration == snapshot.duration &&
        (linkCover == null || previousCover == linkCover);
    if (old.trackId != id &&
        (isPluginTrack ||
            id?.startsWith('radio:') == true ||
            id?.startsWith('podcast:') == true)) {
      _commandError = null;
    }
    _track = id == null
        ? null
        : snapshot.localTagNumbers != null
        ? (reuseTrack
              ? _track
              : _trackWithUpdatedLocalTags(id, requested, snapshot))
        : (hasLiveRadioTitle ? null : requested) ??
              (reuseTrack
                  ? _track
                  : Track(
                      id: id,
                      title: snapshot.title ?? '',
                      artist: snapshot.artist ?? '',
                      album: snapshot.album ?? '',
                      duration: snapshot.duration,
                      quality:
                          requested?.quality ?? const AudioQuality.lossless(''),
                      cover:
                          linkCover ??
                          requested?.cover ??
                          (_track?.id == id && !artworkChanged
                              ? previousCover
                              : null) ??
                          switch (snapshot.artworkUrl) {
                            final url? => broadcastCover(
                              url,
                              () => readNetworkImage(url),
                            ),
                            null => null,
                          } ??
                          CoverArt(
                            id.hashCode,
                            localTrackId:
                                snapshot.hasArtwork &&
                                    snapshot.remoteCover == null &&
                                    !isPluginTrack
                                ? id
                                : null,
                            remoteArtwork: snapshot.remoteCover,
                            loadBytes: snapshot.hasArtwork && isPluginTrack
                                ? (_) => const PluginSourceMedia().artwork(id)
                                : null,
                          ),
                      indexKey: '#',
                    ));
    _playing = snapshot.playing;
    if (_pendingPlaying == _playing) {
      _pendingPlayingTimer?.cancel();
      _pendingPlayingTimer = null;
      _pendingPlaying = null;
    }
    _anchorMs = snapshot.position.inMilliseconds;
    _clock
      ..stop()
      ..reset();
    if (_playing) _clock.start();
    if (old.abLoop != snapshot.abLoop ||
        old.trackId != id ||
        sourceMetadataChanged ||
        previousCover != _track?.cover ||
        oldMode != _mode ||
        old.smartRadioSupported != snapshot.smartRadioSupported ||
        old.smartRadioLoading != snapshot.smartRadioLoading ||
        old.smartRadioStrategy != snapshot.smartRadioStrategy ||
        !listEquals(old.upcoming, snapshot.upcoming) ||
        clockJump ||
        textChanged ||
        old.queueRevision != snapshot.queueRevision ||
        old.queueIndex != snapshot.queueIndex ||
        old.playlistId != snapshot.playlistId ||
        old.playlistMemberId != snapshot.playlistMemberId ||
        old.sleepTimerMinutes != snapshot.sleepTimerMinutes ||
        old.playing != _playing ||
        old.buffering != snapshot.buffering ||
        old.ended != snapshot.ended ||
        old.duration != snapshot.duration ||
        old.speed != snapshot.speed ||
        old.nightcore != snapshot.nightcore ||
        old.speedLocked != snapshot.speedLocked ||
        old.error != snapshot.error ||
        old.exclusive != snapshot.exclusive ||
        old.output != snapshot.output ||
        old.deviceName != snapshot.deviceName ||
        old.audioRouteKey != snapshot.audioRouteKey ||
        old.usbDeviceKey != snapshot.usbDeviceKey ||
        old.dspState != snapshot.dspState ||
        old.dspSampleRateHz != snapshot.dspSampleRateHz ||
        old.dspChannels != snapshot.dspChannels ||
        old.dspReplayGainDb != snapshot.dspReplayGainDb ||
        old.audioRouteKind != snapshot.audioRouteKind ||
        old.audioRouteName != snapshot.audioRouteName ||
        old.sourceMimeType != snapshot.sourceMimeType ||
        old.sourceSampleRateHz != snapshot.sourceSampleRateHz ||
        old.decoderName != snapshot.decoderName ||
        old.sampleRateHz != snapshot.sampleRateHz ||
        old.bitDepth != snapshot.bitDepth ||
        old.dsdMode != snapshot.dsdMode ||
        old.dsdRateHz != snapshot.dsdRateHz ||
        old.pcmUpsampling != snapshot.pcmUpsampling ||
        old.smartTransitionStage != snapshot.smartTransitionStage ||
        old.smartTransitionReason != snapshot.smartTransitionReason ||
        old.hasNext != snapshot.hasNext ||
        old.hasPrevious != snapshot.hasPrevious ||
        old.shuffledNext != snapshot.shuffledNext ||
        old.shuffledNextIndex != snapshot.shuffledNextIndex ||
        old.shuffleRevision != snapshot.shuffleRevision ||
        old.shuffle != snapshot.shuffle ||
        old.nextTitle != snapshot.nextTitle ||
        old.previousTitle != snapshot.previousTitle ||
        old.position != snapshot.position && !_playing) {
      notifyListeners();
    }
  }

  Track _trackWithUpdatedLocalTags(
    String id,
    Track? requested,
    LocalPlaybackSnapshot snapshot,
  ) {
    final previous = requested ?? (_track?.id == id ? _track : null);
    final tags = snapshot.localTagNumbers!;
    return Track(
      id: id,
      title: snapshot.title ?? '',
      artist: snapshot.artist ?? '',
      album: snapshot.album ?? '',
      duration: snapshot.duration,
      quality: previous?.quality ?? const AudioQuality.lossless(''),
      cover: CoverArt(
        previous?.cover.seed ?? id.hashCode,
        localTrackId: snapshot.hasArtwork ? id : null,
      ),
      indexKey: previous?.indexKey ?? '#',
      folder: previous?.folder ?? '',
      favorite: previous?.favorite ?? false,
      sampleRateHz: previous?.sampleRateHz ?? snapshot.sampleRateHz,
      playCount: previous?.playCount ?? 0,
      year: tags.year,
      trackNumber: tags.track,
      discNumber: tags.disc,
    );
  }

  void _clearCommandError() {
    if (_commandError != null) {
      _commandError = null;
      notifyListeners();
    }
  }

  void _selectAfterSuccess(int generation, Object? selection) {
    if (!_disposed &&
        generation == _command &&
        selection == outputSelection?.call()) {
      onLocalPlay?.call();
    }
  }

  Future<void> _run(
    Future<void> Function() command, {
    bool selectPhone = false,
  }) async {
    final generation = ++_command;
    final selection = selectPhone ? outputSelection?.call() : null;
    _clearCommandError();
    try {
      await command();
      if (selectPhone) _selectAfterSuccess(generation, selection);
    } catch (error) {
      if (!_disposed && generation == _command) _reportFailure(error);
    }
  }

  void _reportFailure(Object error) {
    _commandError = switch (error) {
      PlatformException(code: 'trackMissing') => _PlaybackFailure.trackMissing,
      PlatformException(code: 'sleepTimerNoTrackEnd') =>
        _PlaybackFailure.sleepTimerNeedsTrack,
      _ => _PlaybackFailure.serviceUnavailable,
    };
    notifyListeners();
  }

  void _scheduleEnd() {
    _end?.cancel();
    final t = _track;
    if (t == null) return;
    _end = Timer((t.duration - position) * (1 / speed), _advance);
  }

  void _advance() {
    final q = _queue;
    final t = _track;
    if (t == null || q.isEmpty) {
      toggle();
      return;
    }
    final i = _sampleIndex;
    final next = switch (_mode) {
      PlayMode.loopOne => t,
      PlayMode.shuffle => shuffledNext,
      PlayMode.sequential when i == q.length - 1 => null,
      _ => q[(i + 1) % q.length],
    };
    if (next != null) {
      _startSample(
        next,
        index: _mode == PlayMode.shuffle
            ? null
            : _mode == PlayMode.loopOne
            ? i
            : (i + 1) % q.length,
      );
    } else {
      _anchorMs = t.duration.inMilliseconds;
      _clock
        ..stop()
        ..reset();
      _playing = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    _end?.cancel();
    _pendingModeTimer?.cancel();
    _pendingPlayingTimer?.cancel();
    super.dispose();
  }
}

enum _PlaybackFailure { trackMissing, sleepTimerNeedsTrack, serviceUnavailable }

enum PlayMode {
  sequential,
  shuffle,
  loopOne,
  loopAll,
  smartRadio;

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    sequential => l10n.playSequentially,
    loopAll => l10n.repeatAll,
    loopOne => l10n.repeatOne,
    shuffle => l10n.shuffle,
    smartRadio => l10n.localSmartRadio,
  };

  PlayMode get next => values[(index + 1) % values.length];
}

class PlayerScope extends InheritedNotifier<PlayerController> {
  const PlayerScope({
    super.key,
    required PlayerController player,
    required super.child,
  }) : super(notifier: player);

  /// 订阅曲目和播放状态变化（不含逐帧进度）。
  static PlayerController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerScope>()!.notifier!;

  /// 只取控制器、不订阅，用于点击回调。
  static PlayerController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlayerScope>()!.notifier!;
}
