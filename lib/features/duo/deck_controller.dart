import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'deck_key.dart';
import 'duo_protocol.dart';

enum DeckNotice { toggleTimeout, queueChanged, actionFailed, timeout }

/// Where the gamepad selection is: the queue, the output chip in the top bar,
/// or the output panel, which covers the queue while it is open.
enum DeckFocus { queue, chip, panel }

/// The pages of the output panel. The name doubles as the `what` of the
/// page's `query`.
enum DeckPage { signalPath, usbDiagnostics }

/// How the panel's last read ended.
enum DeckRead { loading, ready, failed }

/// Engine B owns selection and temporary scrubbing, not the playback state.
class DeckController extends ChangeNotifier {
  DeckController({this.channel = duoBridge});

  static const _settleInterval = Duration(milliseconds: 500);
  static const _pollInterval = Duration(seconds: 1);
  static const _readTimeout = Duration(seconds: 3);
  final BasicMessageChannel<Object?> channel;
  var _keys = InputTally();
  final anchor = ValueNotifier<DeckAnchor?>(null);
  DeckQueue? queue;
  int selected = -1;
  int reveal = 0;
  bool failed = false;
  DeckNotice? notice;
  String localeTag = '';

  /// The output summary. Null until the main engine sends the first one.
  DeckOutput? output;
  DeckFocus focus = DeckFocus.queue;
  DeckPage page = DeckPage.signalPath;
  int panelRow = 0;

  /// Kinds of the stages, or names of the diagnostics rows, whose details
  /// are showing.
  final expanded = <String>{};

  /// The signal path of the open panel. Null while the first read is out,
  /// after the player was emptied, and until a retry succeeds.
  DeckSignalPath? path;

  /// The USB diagnostics of that page. Same nulls as [path].
  DeckUsbDiagnostics? usb;
  DeckRead read = DeckRead.loading;
  DeckFocus _panelReturn = DeckFocus.queue;
  bool _reading = false;
  int _readSession = 0;
  Timer? _poll;

  int? _engine;
  int _request = 0;
  bool _disposed = false;
  Timer? _hideNotice;
  _PendingToggle? _toggle;
  _PendingExclusive? _exclusive;
  int? _seekTarget;
  Timer? _seekReset;
  int? scrub;

  /// The queue and the playback anchor describe the same state. An empty
  /// queue is settled too, which is what lets ↑ reach the chip from it.
  bool get settled =>
      queue != null &&
      !failed &&
      queue!.revision == anchor.value?.revision &&
      queue!.current == anchor.value?.current;
  bool get synced => settled && queue!.hasValidCurrent;
  bool get hasTrack => synced && anchor.value!.hasTrack;
  bool get connected => _engine != null;
  bool get panelOpen => focus == DeckFocus.panel;
  bool get seekable =>
      hasTrack && anchor.value!.canSeek && anchor.value!.duration > 0;
  bool? get togglePending =>
      _toggle?.confirmed == true ? null : _toggle?.target;
  bool get effectivePlaying =>
      _toggle?.target ?? anchor.value?.playIntent ?? false;

  /// The state a USB exclusive change is waiting for. Null while none is out,
  /// and once the engine has reported it or the request has failed.
  bool? get exclusivePending => _exclusive?.target;

  /// The rows of the open page. A signal path is one row per stage plus the
  /// USB switch; diagnostics are their fixed rows, but only once there is a
  /// device to describe. Nothing to show means no rows at all.
  int get _rows => switch (page) {
    DeckPage.signalPath => path == null ? 0 : path!.stages.length + 1,
    DeckPage.usbDiagnostics =>
      usb?.hasDevice == true ? DeckUsbRow.values.length : 0,
  };

  /// Whether the selection is on the USB exclusive switch.
  bool get onSwitch =>
      page == DeckPage.signalPath &&
      path != null &&
      panelRow == path!.stages.length;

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
        _clearExclusive();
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
        // The next engine knows nothing about the last one's output.
        _forgetPanel();
        focus = DeckFocus.queue;
        output = null;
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
    _clearExclusive();
    _seekReset?.cancel();
    _stopReading();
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
      case 'output':
        final next = DeckOutput.fromMap(data);
        if (next == output) return true;
        output = next;
        // Only the reported state confirms a change, never the reply alone.
        if (_exclusive != null && _exclusive!.target == next.exclusive) {
          _clearExclusive();
        }
        notifyListeners();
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
    // Playback control does not depend on where the selection is.
    switch (key) {
      case DeckKey.x:
        transport('toggle');
        return;
      case DeckKey.l1:
        transport('previous');
        return;
      case DeckKey.r1:
        transport('next');
        return;
      case DeckKey.y:
        return;
      default:
        break;
    }
    switch (focus) {
      case DeckFocus.queue:
        _handleQueue(key);
      case DeckFocus.chip:
        _handleChip(key);
      case DeckFocus.panel:
        _handlePanel(key);
    }
  }

  void _handleQueue(DeckKey key) {
    switch (key) {
      case DeckKey.up:
        // Up from the first row, or from an empty queue, reaches the chip.
        if (!settled) return;
        if (selected <= 0) {
          focus = DeckFocus.chip;
        } else {
          selected--;
        }
        reveal++;
        notifyListeners();
      case DeckKey.down:
        if (!synced) return;
        selected = math.min(selected + 1, queue!.tracks.length - 1);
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
      default:
        break;
    }
  }

  void _handleChip(DeckKey key) {
    switch (key) {
      case DeckKey.a:
        openPanel();
      case DeckKey.b:
      case DeckKey.down:
        // The queue selection never moved, so it is back where it was.
        focus = DeckFocus.queue;
        notifyListeners();
      default:
        break;
    }
  }

  void _handlePanel(DeckKey key) {
    switch (key) {
      case DeckKey.left:
      case DeckKey.right:
        final index = (page.index + (key == DeckKey.left ? -1 : 1)).clamp(
          0,
          DeckPage.values.length - 1,
        );
        if (index != page.index) _showPage(DeckPage.values[index]);
      case DeckKey.up:
      case DeckKey.down:
        final count = _rows;
        if (count == 0) return;
        panelRow = (panelRow + (key == DeckKey.up ? -1 : 1)).clamp(
          0,
          count - 1,
        );
        notifyListeners();
      case DeckKey.a:
        switch (page) {
          case DeckPage.signalPath:
            if (path == null) return;
            if (onSwitch) {
              toggleExclusive();
            } else {
              _toggleStage(panelRow);
            }
          case DeckPage.usbDiagnostics:
            if (_rows == 0) return;
            _toggleUsbRow(panelRow);
        }
      case DeckKey.b:
        // A folded row folds in first; the panel itself closes on the next
        // press.
        if (expanded.isNotEmpty) {
          expanded.clear();
          notifyListeners();
        } else {
          closePanel();
        }
      default:
        break;
    }
  }

  /// Opens the panel over the queue. Closing it lands where it was opened.
  void openPanel() {
    if (!connected || panelOpen) return;
    _panelReturn = focus;
    _showPage(DeckPage.signalPath);
  }

  void togglePanel() {
    if (panelOpen) {
      closePanel();
    } else {
      openPanel();
    }
  }

  void closePanel() {
    if (!panelOpen) return;
    _stopReading();
    focus = _panelReturn;
    notifyListeners();
  }

  void showPage(DeckPage next) {
    if (panelOpen && next != page) _showPage(next);
  }

  /// A row tapped on the panel. On a stage the tap also toggles its details;
  /// the last row is the USB exclusive switch, which the tap flips instead.
  /// A diagnostics row folds its details out and in.
  void selectStage(int index, {bool toggle = false}) {
    if (!panelOpen) return;
    switch (page) {
      case DeckPage.signalPath:
        final stages = path?.stages;
        if (stages == null || index < 0 || index > stages.length) return;
        panelRow = index;
        if (index == stages.length) {
          _requestExclusive();
        } else if (toggle) {
          _toggleStage(index);
        }
      case DeckPage.usbDiagnostics:
        if (index < 0 || index >= _rows) return;
        panelRow = index;
        if (toggle) _toggleUsbRow(index);
    }
    notifyListeners();
  }

  /// Flips USB exclusive access. One change goes out at a time; the engine's
  /// next `output` is what confirms it, not the reply to the request.
  void toggleExclusive() {
    if (_requestExclusive()) notifyListeners();
  }

  /// Sends the change, unless one is already out or the output is not known
  /// yet. Returns whether anything was sent.
  bool _requestExclusive() {
    final current = output;
    if (current == null || _exclusive != null) return false;
    final pending = _PendingExclusive(!current.exclusive);
    _exclusive = pending;
    pending.timeout = Timer(const Duration(seconds: 5), () {
      if (!identical(_exclusive, pending)) return;
      _clearExclusive();
      _showNotice(DeckNotice.timeout);
    });
    unawaited(_command('setExclusive', {'enabled': pending.target}));
    return true;
  }

  void _clearExclusive() {
    _exclusive?.timeout?.cancel();
    _exclusive = null;
  }

  void _toggleStage(int index) {
    final stages = path?.stages;
    if (stages == null || index < 0 || index >= stages.length) return;
    // A stage without details has nothing to show or hide.
    if (!stages[index].facts.isNotEmpty) return;
    if (!expanded.add(stages[index].kind)) expanded.remove(stages[index].kind);
    notifyListeners();
  }

  /// Folds a diagnostics row's details out and in.
  void _toggleUsbRow(int index) {
    if (index < 0 || index >= DeckUsbRow.values.length) return;
    final id = DeckUsbRow.values[index].name;
    if (!expanded.add(id)) expanded.remove(id);
    notifyListeners();
  }

  void _showPage(DeckPage next) {
    _forgetPanel();
    page = next;
    focus = DeckFocus.panel;
    notifyListeners();
    // The first read answers the key that opened the page. Later ones are
    // the once-a-second poll.
    _read();
    _poll = Timer.periodic(_pollInterval, (_) => _read(poll: true));
  }

  /// Forgets the panel and what it was reading. For a page that changes and
  /// for an engine that is replaced alike.
  void _forgetPanel() {
    _stopReading();
    page = DeckPage.signalPath;
    panelRow = 0;
    expanded.clear();
    path = null;
    usb = null;
    read = DeckRead.loading;
  }

  /// Stops polling. A read still out belongs to a page no longer shown.
  void _stopReading() {
    _readSession++;
    _reading = false;
    _poll?.cancel();
    _poll = null;
  }

  /// One read of the open page. A read still waiting for its answer is not
  /// sent again, so a slow engine cannot pile up requests.
  Future<void> _read({bool poll = false}) async {
    final engine = _engine;
    final session = _readSession;
    if (_disposed || _reading || engine == null) return;
    _reading = true;
    // Queries share the request counter with playback commands.
    final request = ++_request;
    Map? reply;
    try {
      final raw = await channel
          .send({
            'type': 'query',
            'engineId': engine,
            'requestId': request,
            'what': page.name,
            // The host logs only a read a key caused, not the periodic poll.
            if (poll) 'poll': true,
          })
          .timeout(_readTimeout);
      if (raw is Map) reply = raw;
    } on Exception {
      // No answer is a failed read. The next poll asks again.
    }
    if (_disposed || session != _readSession) return;
    _reading = false;
    read = DeckRead.failed;
    if (reply != null && reply['requestId'] == request && reply['ok'] == true) {
      try {
        final data = reply['data'];
        switch (page) {
          case DeckPage.signalPath:
            _accept(data == null ? null : DeckSignalPath.fromMap(data as Map));
          case DeckPage.usbDiagnostics:
            // A missing payload means nothing to describe, like an empty one.
            _acceptUsb(
              data == null ? null : DeckUsbDiagnostics.fromMap(data as Map),
            );
        }
        read = DeckRead.ready;
      } catch (_) {
        // A reply that does not parse is as good as none.
      }
    }
    notifyListeners();
  }

  /// A path is replaced every second, and the stages in it come and go.
  void _accept(DeckSignalPath? next) {
    // Read before the swap: the switch is the row after the last stage, so
    // its index moves whenever the stages do.
    final wasOnSwitch = onSwitch;
    path = next;
    final count = _rows;
    // The switch stays under the selection, wherever the stages put it.
    panelRow = wasOnSwitch && count > 0
        ? count - 1
        : panelRow.clamp(0, math.max(count - 1, 0));
    if (next == null) expanded.clear();
  }

  /// Diagnostics are replaced every second, but their rows are fixed, so
  /// only the selection has to stay inside them.
  void _acceptUsb(DeckUsbDiagnostics? next) {
    usb = next;
    panelRow = panelRow.clamp(0, math.max(_rows - 1, 0));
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
    // A row is only reachable by touch or from the queue itself.
    focus = DeckFocus.queue;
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
    // A skip from the chip takes the cursor back to the queue, so it lands
    // on the new track instead of staying on the chip.
    if (focus == DeckFocus.chip && (action == 'next' || action == 'previous')) {
      focus = DeckFocus.queue;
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
    if (action == 'setExclusive') _clearExclusive();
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

/// A USB exclusive change that is out. It ends with the engine reporting
/// the target, a failed reply, or five seconds.
class _PendingExclusive {
  _PendingExclusive(this.target);

  final bool target;
  Timer? timeout;
}
