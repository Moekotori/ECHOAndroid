import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/localization.dart';

/// 旧版 PC 可能没有 playbackId。同一首在队列里可以出现多次。
extension RemotePlaybackIdentity on RemotePlayback {
  Object get playbackKey =>
      (device, epoch, playbackId, currentQueueId, trackId ?? title, durationMs);
}

/// 发到 PC 播放队列的一首歌。样例会话没有真实曲库，靠标题和时长回显。
class PcQueueEntry {
  const PcQueueEntry({
    required this.id,
    required this.title,
    required this.artist,
    required this.durationMs,
  });
  final String id, title, artist;
  final int durationMs;
}

/// 没有 Echo Link 曲库命令的会话（样例）用它接收「在电脑上播放」。
abstract interface class PcQueueTarget {
  Future<RemotePlayback> playQueue(List<PcQueueEntry> queue, int startIndex);

  /// 在电脑队列里前后换曲：[delta] 为 1 下一首，-1 上一首。
  Future<RemotePlayback> skip(int delta);
}

class RemoteController extends ChangeNotifier {
  RemoteController({
    this.pcOutputOnly = false,
    this.defaultPhonePresence = true,
  });

  final bool pcOutputOnly;
  final bool defaultPhonePresence;
  RemoteSession? _session;
  Object _sessionKey = Object();

  /// 同名设备重连或更换播放区后，旧手势不能再控制当前输出。
  Object get sessionKey => (_sessionKey, connectedDevice?.activeZone);
  Timer? _timer;
  StreamSubscription<LinkPlaybackEvent>? _events;
  LinkShuffleRule? _pendingShuffleRule;
  int _revision = 0;
  bool _foreground = true;
  RemotePlayback? playback;
  LinkException? _error;
  bool get hasError => _error != null;
  bool get requiresPairing =>
      _error?.code == 'credential_missing' ||
      (_error?.status == 401 &&
          _error?.code != 'invalid_or_expired_event_ticket');
  bool get accessDenied => _error?.status == 403;
  bool get canAutoReconnect =>
      !requiresPairing && !accessDenied && companion?.canRetryConnect != false;

  String? errorLabel(AppLocalizations l10n) => switch (_error) {
    LinkException(
      code: 'mobileRemoteDisconnected' || 'invalid_or_expired_event_ticket',
    ) =>
      l10n.remoteConnectionInterrupted,
    LinkException(code: 'mobileNoTrackToResume') => l10n.noTrackToResume,
    LinkException(code: 'mobileTrackChanged') => l10n.remoteTrackChanged,
    LinkException(code: 'mobileStreamExpired') => l10n.remoteStreamExpired,
    LinkException(code: 'mobileHandoffNotReady') =>
      l10n.linkQueueHandoffNotReady,
    LinkException(code: 'mobileTrackFromAnotherSource') =>
      l10n.phoneTrackFromAnotherSource,
    LinkException(
      code: 'invalid_or_expired_pairing' ||
          'credential_missing' ||
          'pairing_required',
    ) =>
      l10n.linkPairRequired,
    LinkException(status: 401) => l10n.linkPairRequired,
    LinkException(status: 403) => l10n.linkTestAuthorizeAgain,
    LinkException(code: 'stale_playback' || 'stale_queue') =>
      l10n.remoteTrackChanged,
    LinkException(code: 'hqplayer_unavailable') => l10n.linkHqPlayerUnavailable,
    LinkException() =>
      _reachable ? l10n.remotePlaybackFailed : l10n.remoteReadFailed,
    null =>
      connectedPlayback?.outputErrorCode == 'hqplayer_unavailable'
          ? l10n.linkHqPlayerUnavailable
          : null,
  };
  bool preview = false;
  bool busy = false;

  /// 遥控模式：开启时 PC 曲库的点播交给电脑输出，手机只当遥控器；
  /// 关闭时从 PC 取流在手机上播放。归当前会话所有，断开或换设备即复位。
  bool _remoteMode = false;
  int _selectionRevision = 0;
  Object get outputSelection => (sessionKey, _selectionRevision);
  bool get remoteMode => pcOutputOnly ? canUseRemoteMode : _remoteMode;
  late bool phonePresenceEnabled = defaultPhonePresence;
  bool get canUseRemoteMode =>
      connectedDevice?.canControlPlayback == true ||
      preview && connectedPlayback != null;

  DateTime receivedAt = DateTime.now();
  bool get hasSession => _session != null;
  bool _reachable = false;
  LinkDevice? get connectedDevice =>
      _reachable ? companion?.currentDevice : null;
  RemotePlayback? get connectedPlayback => _reachable ? playback : null;

  LinkPlayingMedia? get playingMedia {
    final now = connectedPlayback;
    final media = companion?.playingMedia;
    return now != null &&
            media?.matches(now, connectedDevice?.activeZone ?? 1) == true
        ? media
        : null;
  }

  CompanionSession? get companion => switch (_session) {
    final CompanionSession session => session,
    _ => null,
  };

  void open(
    RemoteSession session, {
    required bool sample,
    bool connected = false,
  }) {
    _reset();
    _session = session;
    preview = sample;
    unawaited(
      _run(
        () async => connected && session is CompanionSession
            ? session.currentPlayback
            : await _readStatus(session),
        readingStatus: true,
        interactive: true,
      ),
    );
  }

  void _reset() {
    _revision++;
    _sessionKey = Object();
    _timer?.cancel();
    _stopWatching();
    _session?.close();
    _session = null;
    _sendingHandoff = false;
    _pendingShuffleRule = null;
    playback = null;
    _reachable = false;
    _error = null;
    busy = false;
    preview = false;
    _remoteMode = false;
    phonePresenceEnabled = defaultPhonePresence;
  }

  bool _sendingHandoff = false;
  bool get sendingHandoff => _sendingHandoff;

  /// A consent dialog and the subsequent command belong to one PC session.
  Future<void> sendHandoff(
    CompanionSession session,
    Future<void> Function() send,
  ) async {
    if (_sendingHandoff || !identical(session, companion)) return;
    _sendingHandoff = true;
    notifyListeners();
    try {
      await send();
    } finally {
      if (identical(session, companion)) {
        _sendingHandoff = false;
        notifyListeners();
      }
    }
  }

  void setRemoteMode(bool value) {
    _selectionRevision++;
    if (pcOutputOnly || value == remoteMode || (value && !canUseRemoteMode)) {
      return;
    }
    _remoteMode = value;
    notifyListeners();
  }

  void setPhonePresence(bool value) {
    if (value == phonePresenceEnabled ||
        value && connectedDevice?.capabilities['phonePresence'] != true) {
      return;
    }
    phonePresenceEnabled = value;
    notifyListeners();
  }

  /// 以电脑最近一次回报为准，队列边界、只读和正在处理命令时不接收切歌。
  bool canSkip(int delta) {
    final now = connectedPlayback;
    if (!canUseRemoteMode || now == null || busy) return false;
    return switch (delta) {
      1 => now.canNext,
      -1 => now.canPrevious,
      _ => false,
    };
  }

  /// 电脑上换曲。只在当前会话接受了指令后才给手势反馈。
  bool skip(int delta) {
    final session = _session;
    if (!canSkip(delta)) return false;
    final Future<RemotePlayback> Function()? action = switch (session) {
      final CompanionSession s => delta > 0 ? s.next : s.previous,
      final PcQueueTarget s => () => s.skip(delta),
      _ => null,
    };
    if (action == null) return false;
    unawaited(_run(action, interactive: true));
    return true;
  }

  Duration get position {
    final now = connectedPlayback;
    if (now == null) return Duration.zero;
    final elapsed = now.playing
        ? DateTime.now().difference(receivedAt).inMilliseconds
        : 0;
    final ms = now.positionMs + (elapsed * now.playbackRate).round();
    return Duration(
      milliseconds: now.durationMs > 0 ? ms.clamp(0, now.durationMs) : ms,
    );
  }

  double progress() {
    final duration = connectedPlayback?.durationMs ?? 0;
    return duration > 0 ? position.inMilliseconds / duration : 0;
  }

  void _acceptPlayback(RemotePlayback? next) {
    // HTTP and SSE can deliver the same cached revision. A repeated frame
    // must not rewind the clock, especially during playlist-only events.
    if (!identical(playback, next)) receivedAt = DateTime.now();
    playback = next;
  }

  /// 遥控模式下的点播：整段队列替换到 PC，从 [startIndex] 开始。
  void playOnPc(List<PcQueueEntry> queue, int startIndex) {
    final session = _session;
    if (session == null || !canUseRemoteMode || queue.isEmpty) return;
    setRemoteMode(true);
    final Future<RemotePlayback> Function() action = switch (session) {
      final CompanionSession s => () => s.replaceQueue([
        for (final e in queue) e.id,
      ], startIndex: startIndex),
      final PcQueueTarget s => () => s.playQueue(queue, startIndex),
      _ => () => session.read(),
    };
    // 新点播取代在途请求，旧响应被丢弃；点播有副作用，失败不自动重试。
    unawaited(_run(action, interactive: true));
  }

  void disconnect() {
    _reset();
    notifyListeners();
  }

  void setForeground(bool value) {
    _foreground = value;
    if (!value) {
      _timer?.cancel();
      _stopWatching();
    }
    if (value && !busy && canAutoReconnect) refresh();
  }

  void refresh() {
    final session = _session;
    if (session != null && !busy) {
      if (hasError) _stopWatching();
      unawaited(
        _run(
          () => _readStatus(session),
          readingStatus: true,
          interactive: hasError,
        ),
      );
    }
  }

  /// 续连中的电脑首次出现在局域网里，提前做一次静默重试。
  void retryWhenSeen() {
    if (busy ||
        _reachable ||
        !_transientConnectionError ||
        companion?.canRetryConnect != true) {
      return;
    }
    _stopWatching();
    _retry();
  }

  /// 自动重试不占用 [busy]：电脑不在线时界面保持离线，不每隔几秒闪一次「连接中」。
  void _retry() {
    final session = _session;
    if (session == null || busy) return;
    unawaited(_run(() => _readStatus(session), readingStatus: true));
  }

  Future<RemotePlayback?> _readStatus(RemoteSession session) async {
    if (session is CompanionSession && session.currentDevice == null) {
      final device = await session.connect();
      return device.canControlPlayback ? session.currentPlayback : null;
    }
    if (session is CompanionSession &&
        session.currentDevice?.canControlPlayback == false) {
      await session.catalog.device();
      return null;
    }
    return session.read();
  }

  void toggle() {
    final session = _session;
    if (session != null && _reachable && !busy) {
      unawaited(_run(session.toggle, interactive: true));
    }
  }

  void stop() {
    final session = companion;
    if (session != null && canUseRemoteMode && !busy) {
      unawaited(_run(session.stop, interactive: true));
    }
  }

  void seek(int position, {String? playbackId}) {
    final session = _session;
    if (session != null && _reachable && !busy) {
      unawaited(
        _run(
          () => session is CompanionSession
              ? session.seek(position, playbackId: playbackId)
              : session.seek(position),
          interactive: true,
        ),
      );
    }
  }

  void setVolume(double volume) {
    final session = companion;
    if (session == null ||
        !_reachable ||
        busy ||
        playback?.volumeControlEnabled != true) {
      return;
    }
    unawaited(_run(() => session.setVolume(volume), interactive: true));
  }

  void setPlaybackOrder(LinkPlaybackOrder order) {
    final session = companion;
    if (session != null &&
        !busy &&
        connectedDevice?.supportsPlaybackAction('setPlaybackOrder') == true) {
      unawaited(_run(() => session.setPlaybackOrder(order), interactive: true));
    }
  }

  bool get supportsShuffleRule =>
      connectedDevice?.supportsPlaybackAction('setShuffleRule') == true;

  void setShuffleRule(LinkShuffleRule rule) {
    if (!supportsShuffleRule) return;
    _pendingShuffleRule = rule;
    _sendPendingShuffleRule();
  }

  void _sendPendingShuffleRule() {
    final rule = _pendingShuffleRule;
    if (busy || rule == null) return;
    _pendingShuffleRule = null;
    final session = companion;
    if (session == null || !supportsShuffleRule) return;
    unawaited(_run(() => session.setShuffleRule(rule), interactive: true));
  }

  void setPlaybackRate(double value) {
    final session = companion;
    if (session != null &&
        !busy &&
        connectedDevice?.supportsPlaybackAction('setPlaybackRate') == true) {
      unawaited(_run(() => session.setPlaybackRate(value), interactive: true));
    }
  }

  void continuePlayback(
    Future<RemotePlayback> Function(CompanionSession, bool Function()) action, {
    required bool onPc,
  }) {
    final session = companion;
    if (session == null || !_reachable || busy || !_foreground) return;
    final target = outputSelection;
    unawaited(
      _run(() async {
        bool isCurrent() =>
            _foreground &&
            identical(_session, session) &&
            outputSelection == target;
        final state = await action(session, isCurrent);
        if (isCurrent()) setRemoteMode(onPc);
        return state;
      }, interactive: true),
    );
  }

  void selectZone(int zone) {
    final session = companion;
    if (session == null ||
        busy ||
        !canAutoReconnect ||
        session.currentDevice?.playbackZones.contains(zone) != true) {
      return;
    }
    _stopWatching();
    _pendingShuffleRule = null;
    unawaited(_run(() => session.selectZone(zone), interactive: true));
  }

  Future<void> _run(
    Future<RemotePlayback?> Function() action, {
    bool interactive = false,
    bool readingStatus = false,
  }) async {
    final revision = ++_revision;
    _timer?.cancel();
    if (interactive) {
      busy = true;
      notifyListeners();
    }
    try {
      final next = await action();
      if (revision != _revision) return;
      final session = _session;
      _acceptPlayback(
        session is CompanionSession ? session.currentPlayback ?? next : next,
      );
      _reachable = true;
      _error = null;
    } catch (e) {
      if (revision != _revision) return;
      if (readingStatus || e is LinkException && e.authorizationRejected) {
        _reachable = false;
      }
      _error = e is LinkException
          ? e
          : const LinkException('Echo Link playback request failed');
    } finally {
      if (revision == _revision) {
        busy = false;
        if (!canAutoReconnect) {
          _stopWatching();
        } else if (_foreground) {
          final session = _session;
          if (session is CompanionSession) {
            if (session.currentDevice?.canControlPlayback == true) {
              _watch(session);
            } else if (session.currentDevice?.role == LinkRole.libraryOnly ||
                session.canRetryConnect && _transientConnectionError) {
              _timer = Timer(const Duration(seconds: 8), _retry);
            }
          } else if (!hasError) {
            _timer = Timer(const Duration(seconds: 2), refresh);
          }
        }
        notifyListeners();
        _sendPendingShuffleRule();
      }
    }
  }

  bool get _transientConnectionError => switch (_error) {
    LinkException(code: 'credential_missing') => false,
    LinkException(:final status) =>
      status == null || status == 408 || status == 429 || status >= 500,
    null => false,
  };

  void _watch(CompanionSession session) {
    _events ??= session.events.listen(
      (event) {
        if (!_foreground || !identical(_session, session)) return;
        _reachable = true;
        _acceptPlayback(event.playback);
        if (!busy) _error = null;
        notifyListeners();
      },
      onError: (Object problem) {
        if (!_foreground || !identical(_session, session)) return;
        // 电脑拒绝授权后会话已停止推送。清掉订阅，手动重连成功后才能重新监听。
        if (problem is LinkException &&
            problem.authorizationRejected &&
            problem.code != 'invalid_or_expired_event_ticket') {
          _stopWatching();
        }
        if (busy) return;
        _reachable = false;
        _error = problem is LinkException
            ? problem
            : const LinkException(
                'Echo Link disconnected',
                code: 'mobileRemoteDisconnected',
              );
        notifyListeners();
      },
    );
  }

  void _stopWatching() {
    final subscription = _events;
    _events = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }
}
