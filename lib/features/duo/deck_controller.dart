import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'deck_key.dart';
import 'duo_protocol.dart';

enum DeckNotice { toggleTimeout, queueChanged, actionFailed, timeout }

/// Engine B owns selection and temporary scrubbing, not the playback state.
class DeckController extends ChangeNotifier {
  DeckController({this.channel = duoBridge});

  static const _settleInterval = Duration(milliseconds: 500);
  final BasicMessageChannel<Object?> channel;
  var _keys = InputTally();
  final anchor = ValueNotifier<DeckAnchor?>(null);
  DeckQueue? queue;
  int selected = -1;
  int reveal = 0;
  bool failed = false;
  DeckNotice? notice;
  String localeTag = '';
  int? _engine;
  int _request = 0;
  bool _disposed = false;
  Timer? _hideNotice;
  _PendingToggle? _toggle;
  int? _seekTarget;
  Timer? _seekReset;
  int? scrub;

  bool get synced =>
      queue != null &&
      queue!.hasValidCurrent &&
      !failed &&
      queue!.revision == anchor.value?.revision &&
      queue!.current == anchor.value?.current;
  bool get hasTrack => synced && anchor.value!.hasTrack;
  bool get seekable =>
      hasTrack && anchor.value!.canSeek && anchor.value!.duration > 0;
  bool? get togglePending =>
      _toggle?.confirmed == true ? null : _toggle?.target;
  bool get effectivePlaying =>
      _toggle?.target ?? anchor.value?.playIntent ?? false;

  Future<void> connect() async {
    channel.setMessageHandler(receive);
    try {
      final id = await channel
          .send({'type': 'ready', 'proto': 3})
          .timeout(const Duration(seconds: 6));
      if (_disposed) return;
      if (id is! int) throw const FormatException('Missing engine id');
      if (_engine != null && _engine != id) {
        _clearToggle();
        _resetSeek();
        _keys = InputTally();
        _hideNotice?.cancel();
        _hideNotice = null;
        notice = null;
        selected = -1;
        queue = null;
        anchor.value = null;
        failed = false;
        _request = 0;
        notifyListeners();
      }
      _engine = id;
    } on Exception {
      if (!_disposed) {
        failed = true;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    channel.setMessageHandler(null);
    _hideNotice?.cancel();
    _clearToggle();
    _seekReset?.cancel();
    anchor.dispose();
    super.dispose();
  }

  Future<Object?> receive(Object? data) async {
    if (_disposed ||
        data is! Map ||
        _engine == null ||
        data['engineId'] != _engine) {
      return false;
    }
    switch (data['type']) {
      case 'locale':
        if (data['tag'] case final String tag) {
          localeTag = tag;
          notifyListeners();
        }
      case 'queueIndex':
      case 'queueSnapshot':
        final previous = queue;
        final DeckQueue next;
        if (data['type'] == 'queueIndex') {
          if (failed ||
              previous == null ||
              previous.revision != data['revision']) {
            return false;
          }
          next = DeckQueue.withIndex(previous, data['currentIndex'] as int?);
        } else {
          next = DeckQueue.fromMap(data);
        }
        final changed =
            previous?.revision != next.revision ||
            previous?.current != next.current;
        if (changed || !next.hasValidCurrent) {
          _clearToggle();
          _resetSeek();
        }
        if (next.tracks.isEmpty) {
          selected = -1;
        } else if (next.hasValidCurrent &&
            (changed || selected < 0 || selected >= next.tracks.length)) {
          selected = next.initialSelection;
          reveal++;
        } else if (failed) {
          // A retry can remount the list with the same revision and selection.
          reveal++;
        }
        queue = next;
        failed = false;
        notifyListeners();
      case 'queueError':
        _clearToggle();
        failed = true;
        _resetSeek();
        notifyListeners();
        return null;
      case 'playback':
        final next = DeckAnchor.fromMap(data);
        final old = anchor.value;
        if (old != null && next.seq <= old.seq) return false;
        final changed =
            old?.current != next.current || old?.revision != next.revision;
        if (changed || !next.hasTrack) _clearToggle();
        if (changed || next.duration != old?.duration || !next.canSeek) {
          _resetSeek();
        }
        anchor.value = next;
        _checkToggle();
        // Only the transport section listens to the periodic clock corrections.
        if (changed ||
            old?.playing != next.playing ||
            old?.buffering != next.buffering ||
            old?.playIntent != next.playIntent ||
            old?.hasTrack != next.hasTrack) {
          notifyListeners();
        }
      case 'key':
        final key = DeckKey.byCode[data['key']];
        final phase = data['phase'];
        if (key == null || phase is! String) return 'invalid';
        final effect = _keys.accept(key, phase);
        // 'up' is both a direction and a release phase. Never act on release.
        if (phase != 'up' && effect == key.code) _handle(key);
        return effect;
      default:
        return false;
    }
    return true;
  }

  void _resetSeek() {
    scrub = null;
    _seekTarget = null;
    _seekReset?.cancel();
  }

  void _handle(DeckKey key) {
    switch (key) {
      case DeckKey.up:
      case DeckKey.down:
        if (!synced) return;
        selected = (selected + (key == DeckKey.up ? -1 : 1)).clamp(
          0,
          queue!.tracks.length - 1,
        );
        reveal++;
        notifyListeners();
      case DeckKey.left:
      case DeckKey.right:
        if (!seekable || scrub != null) return;
        final from = _seekTarget ?? anchor.value!.position;
        seek(from + (key == DeckKey.left ? -5000 : 5000));
      case DeckKey.a:
        play(selected);
      case DeckKey.b:
        cancel();
      case DeckKey.x:
        transport('toggle');
      case DeckKey.l1:
        transport('previous');
      case DeckKey.r1:
        transport('next');
      case DeckKey.y:
        break;
    }
  }

  void cancel() {
    if (scrub != null) {
      scrub = null;
    } else {
      selected = queue?.initialSelection ?? -1;
      reveal++;
    }
    notifyListeners();
  }

  void play(int index) {
    if (!synced || index < 0 || index >= queue!.tracks.length) return;
    selected = index;
    reveal++;
    notifyListeners();
    unawaited(
      _command('playQueueItem', {
        'index': index,
        'trackId': queue!.tracks[index].id,
        'queueRevision': queue!.revision,
      }),
    );
  }

  void transport(String action) {
    if (!hasTrack) return;
    if (action == 'previous' && !anchor.value!.hasPrevious) return;
    if (action == 'next' && !anchor.value!.hasNext) return;
    if (action == 'toggle') {
      // Never invert an ambiguous native state while a late reversal is masked.
      if (togglePending != null ||
          effectivePlaying != anchor.value!.playIntent) {
        return;
      }
      _clearToggle();
      final pending = _PendingToggle(anchor.value!);
      _toggle = pending;
      pending.timeout = Timer(const Duration(seconds: 5), () {
        if (!identical(_toggle, pending)) return;
        _clearToggle();
        _showNotice(DeckNotice.toggleTimeout);
      });
      notifyListeners();
    }
    unawaited(_command(action));
  }

  // ACK and native state are independent. Keep the optimistic target until the
  // matching newer state is stable, so transient playback updates cannot flip it.
  void _checkToggle() {
    final pending = _toggle;
    final next = anchor.value;
    if (pending == null ||
        !pending.accepted ||
        pending.confirmed ||
        next == null) {
      return;
    }
    if (next.seq <= pending.from.seq || next.playIntent != pending.target) {
      pending.stable?.cancel();
      pending.stable = null;
      return;
    }
    pending.stable ??= Timer(_settleInterval, () {
      if (!identical(_toggle, pending)) return;
      pending.confirmed = true;
      pending.timeout?.cancel();
      // Allow another deliberate tap now. Keep the icon through one more clock
      // tick in case the two native callbacks straddle the confirmation boundary.
      pending.stable = Timer(_settleInterval, () {
        _clearToggle();
        notifyListeners();
      });
      notifyListeners();
    });
  }

  void _clearToggle() {
    final pending = _toggle;
    pending?.timeout?.cancel();
    pending?.stable?.cancel();
    _toggle = null;
  }

  void _showNotice(DeckNotice message) {
    notice = message;
    _hideNotice?.cancel();
    _hideNotice = Timer(const Duration(seconds: 3), () {
      notice = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void beginDrag(int value) {
    if (!seekable) return;
    scrub = value.clamp(0, anchor.value!.duration);
    notifyListeners();
  }

  void drag(int value) {
    // A cancellation or track change invalidates the rest of this gesture.
    if (scrub != null) beginDrag(value);
  }

  void commitDrag() {
    final target = scrub;
    scrub = null;
    if (target != null) seek(target);
  }

  void seek(int value) {
    if (!seekable) return;
    final target = value.clamp(0, anchor.value!.duration);
    _seekTarget = target;
    _seekReset?.cancel();
    _seekReset = Timer(
      const Duration(milliseconds: 550),
      () => _seekTarget = null,
    );
    notifyListeners();
    unawaited(
      _command('seek', {
        'positionMs': target,
        'queueRevision': queue!.revision,
        'currentIndex': queue!.current,
      }),
    );
  }

  Future<void> retry() async {
    if (_engine == null) {
      failed = false;
      notifyListeners();
      await connect();
    } else {
      // Keep stale rows disabled until a fresh snapshot is received.
      await _command('refresh');
    }
  }

  Future<void> _command(
    String action, [
    Map<String, Object?> fields = const {},
  ]) async {
    final engine = _engine;
    if (engine == null || _disposed) return;
    final pending = action == 'toggle' ? _toggle : null;
    final request = ++_request;
    DeckNotice? error;
    try {
      final response = await channel
          .send({
            'type': action == 'refresh' ? 'refresh' : 'command',
            'engineId': engine,
            'requestId': request,
            'action': action,
            ...fields,
          })
          .timeout(const Duration(seconds: 5));
      if (response is! Map ||
          response['requestId'] != request ||
          response['ok'] != true) {
        error = response is Map && response['error'] == 'queueChanged'
            ? DeckNotice.queueChanged
            : DeckNotice.actionFailed;
      }
    } on Exception {
      error = DeckNotice.timeout;
    }
    if (_disposed || engine != _engine) return;
    if (pending != null) {
      if (!identical(pending, _toggle)) return;
      if (error == null) {
        pending.accepted = true;
        _checkToggle();
      } else {
        _clearToggle();
      }
    }
    if (error == null) return;
    if (action == 'refresh') failed = true;
    if (action == 'seek') _resetSeek();
    _showNotice(error);
  }

  Future<void> exit() async {
    _clearToggle();
    notifyListeners();
    await channel.send({'type': 'exit', 'engineId': _engine});
  }
}

class _PendingToggle {
  _PendingToggle(this.from);

  final DeckAnchor from;
  bool get target => !from.playIntent;
  bool accepted = false;
  bool confirmed = false;
  Timer? timeout;
  Timer? stable;
}
