import 'dart:async';

import 'package:echo_link/echo_link.dart';

import '../player/player_controller.dart';
import 'remote_controller.dart';

typedef _PhoneSong = ({
  String title,
  String artist,
  String? album,
  int? durationMs,
  double rate,
});

/// Publishes native playback on the current Link session, including background playback.
class LinkPhonePresence {
  LinkPhonePresence(this._remote, this._player);

  final RemoteController _remote;
  final PlayerController _player;
  Timer? _timer;
  CompanionSession? _publishedTo;
  _PhoneSong? _published;
  final Stopwatch _clock = Stopwatch()..start();
  int? _publishedStart;
  bool _uncertain = false;
  bool _sending = false;
  bool _changedDuringSend = false;
  bool _disposed = false;

  void start() {
    _remote.addListener(_changed);
    _player.addListener(_changed);
    _changed();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_report(heartbeat: true));
    });
  }

  void _changed() => unawaited(_report());

  Future<void> _report({bool heartbeat = false}) async {
    if (_disposed) return;
    final session = _remote.companion;
    final playback = _player.nativeState;
    _PhoneSong? desired;
    int? positionMs;
    int? start;
    if (_remote.phonePresenceEnabled &&
        session?.currentDevice?.capabilities['phonePresence'] == true &&
        _player.isNative &&
        playback.playing &&
        playback.trackId != null) {
      final title = _bound(playback.title ?? _player.track?.title ?? '');
      if (title.isNotEmpty) {
        final detailed =
            session?.currentDevice?.capabilities['phonePresenceDetails'] ==
            true;
        final duration = _player.duration.inMilliseconds;
        final timed =
            detailed &&
            !_player.isRadio &&
            duration > 0 &&
            duration <= const Duration(days: 7).inMilliseconds;
        final rate = timed ? _player.speed.clamp(0.25, 4.0).toDouble() : 1.0;
        desired = (
          title: title,
          artist: _bound(playback.artist ?? _player.track?.artist ?? ''),
          album: detailed
              ? _bound(playback.album ?? _player.track?.album ?? '')
              : null,
          durationMs: timed ? duration : null,
          rate: rate,
        );
        if (timed) {
          positionMs = _player.position.inMilliseconds.clamp(0, duration);
          start = _clock.elapsedMilliseconds - (positionMs / rate).round();
        }
      }
    }
    if (_sending) {
      _changedDuringSend = true;
      return;
    }
    if (!identical(session, _publishedTo)) {
      _published = null;
      _publishedStart = null;
      _uncertain = false;
      _publishedTo = session;
    }
    final previousStart = _publishedStart;
    final jumped =
        start != null &&
        previousStart != null &&
        (start - previousStart).abs() >= 1000;
    if (session == null ||
        (!jumped &&
            desired == _published &&
            (!heartbeat || desired == null && !_uncertain))) {
      return;
    }
    _sending = true;
    try {
      await session.updatePhonePresence(
        title: desired?.title,
        artist: desired?.artist ?? '',
        album: desired?.album,
        durationMs: desired?.durationMs,
        positionMs: positionMs,
        playbackRate: positionMs == null ? null : desired?.rate,
      );
      _published = desired;
      _uncertain = false;
    } on Exception {
      // A lost acknowledgement may hide a successful write. Retry on the next
      // heartbeat, or immediately if the intended track changes.
      _published = desired;
      _uncertain = true;
    } finally {
      _publishedStart = start;
      _sending = false;
      if (_changedDuringSend) {
        _changedDuringSend = false;
        unawaited(_report());
      }
    }
  }

  String _bound(String value) {
    final result = StringBuffer();
    for (final rune in value.runes) {
      if (rune < 32 || (rune >= 127 && rune <= 159)) continue;
      if (result.length + (rune > 0xffff ? 2 : 1) > 256) break;
      result.writeCharCode(rune);
    }
    return result.toString().trim();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _remote.removeListener(_changed);
    _player.removeListener(_changed);
  }
}
