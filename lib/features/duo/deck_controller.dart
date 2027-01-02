import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../player/player_controller.dart';
import 'deck_key.dart';
import 'deck_library.dart';
import 'duo_protocol.dart';

enum DeckNotice {
  toggleTimeout,
  queueChanged,
  actionFailed,
  timeout,
  libraryChanged,
}

/// Where the gamepad selection is: the queue, the output chip or the
/// library tabs in the top bar, the output panel which covers the queue
/// while it is open, or the library which covers it likewise.
/// The top bar's buttons, left to right. The chip is not a page: selecting
/// it leaves the page under it alone.
enum DeckTop { queue, albums, output }

/// Where the keys are: a top bar button, the queue list, the album page
/// (cover grid or one album's songs), or the output panel.
enum DeckFocus { top, queue, library, panel }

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

  /// 上屏正在显示没有时间轴的静态歌词：它自己不会走，翻页键亮出，
  /// 点一下让上屏翻一页。
  bool lyricsStatic = false;

  /// The output summary. Null until the main engine sends the first one.
  DeckOutput? output;
  DeckFocus focus = DeckFocus.queue;

  /// The top bar button that holds the keys while [focus] is [DeckFocus.top].
  DeckTop top = DeckTop.queue;
  DeckPage page = DeckPage.signalPath;
  int panelRow = 0;

  /// The library, and where the top-bar tabs point while it is open:
  /// 0 the queue, 1 the albums tab. A tab index alone is not the view; the
  /// state of [library] is.
  final library = DeckLibrary();
  int _librarySession = 0;

  /// Whether the album page is the page under the top bar.
  bool _albumOpen = false;

  /// Kinds of the stages, or names of the diagnostics rows, whose details
  /// are showing.
  final expanded = <String>{};

  /// The signal path of the open panel. Null while the first read is out,
  /// after the player was emptied, and until a retry succeeds.
  DeckSignalPath? path;

  /// The USB diagnostics of that page. Same nulls as [path].
  DeckUsbDiagnostics? usb;
  DeckRead read = DeckRead.loading;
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

  /// The album page covers the queue while it is open, by key or touch.
  bool get libraryOpen => _albumOpen;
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
        _forgetLibrary();
        _albumOpen = false;
        focus = DeckFocus.queue;
        top = DeckTop.queue;
        output = null;
        lyricsStatic = false;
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
            old?.hasTrack != next.hasTrack ||
            old?.playMode != next.playMode ||
            old?.canCycleMode != next.canCycleMode) {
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
      case 'lyrics':
        final next = data['static'] == true;
        if (next == lyricsStatic) return true;
        lyricsStatic = next;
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
      case DeckKey.l2:
        cycleMode();
        return;
      case DeckKey.y:
        // Y is the album page switch wherever the keys are. Closed, it
        // opens on the cover grid; open, it closes back onto the queue.
        // From the panel it closes the panel and opens the grid.
        if (panelOpen) {
          closePanel();
          _albumOpen = false;
          _forgetLibrary();
          openLibrary();
        } else if (_albumOpen) {
          closeLibrary();
        } else {
          openLibrary();
        }
        return;
      default:
        break;
    }
    switch (focus) {
      case DeckFocus.top:
        _handleTop(key);
      case DeckFocus.queue:
        _handleQueue(key);
      case DeckFocus.panel:
        _handlePanel(key);
      case DeckFocus.library:
        _handleLibrary(key);
    }
  }

  void _handleQueue(DeckKey key) {
    switch (key) {
      case DeckKey.up:
        // Up from the first row, or from an empty queue, reaches the top
        // bar's queue button; ←→ goes on to albums and the output chip.
        if (!settled) return;
        if (selected <= 0) {
          focus = DeckFocus.top;
          top = DeckTop.queue;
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
        _scrub(key);
      case DeckKey.a:
        // Nothing to play yet: A is the way into the library, like the
        // empty queue's button is.
        if (queue != null && queue!.tracks.isEmpty) {
          openLibrary();
        } else {
          play(selected);
        }
      case DeckKey.b:
        cancel();
      default:
        break;
    }
  }

  /// Five seconds back or forward on the queue and on an album's list.
  void _scrub(DeckKey key) {
    if (!seekable || scrub != null) return;
    final from = _seekTarget ?? anchor.value!.position;
    seek(from + (key == DeckKey.left ? -5000 : 5000));
  }

  /// The top bar is one row: ←→ moves between its buttons and the page
  /// follows the highlight. The output button leaves the page under it
  /// alone; ↓ enters that page and A opens the panel. Ends do not wrap.
  void _handleTop(DeckKey key) {
    switch (key) {
      case DeckKey.left:
        switch (top) {
          case DeckTop.queue:
            return;
          case DeckTop.albums:
            _selectTop(DeckTop.queue);
          case DeckTop.output:
            _selectTop(DeckTop.albums);
        }
      case DeckKey.right:
        switch (top) {
          case DeckTop.queue:
            _selectTop(DeckTop.albums);
          case DeckTop.albums:
            _selectTop(DeckTop.output);
          case DeckTop.output:
            return;
        }
      case DeckKey.down:
      case DeckKey.a:
        switch (top) {
          case DeckTop.queue:
            focus = DeckFocus.queue;
          case DeckTop.albums:
            focus = DeckFocus.library;
          case DeckTop.output:
            if (key == DeckKey.a) {
              openPanel();
              return;
            }
            focus = _albumOpen ? DeckFocus.library : DeckFocus.queue;
        }
        notifyListeners();
      case DeckKey.b:
        // Back to the queue list, closing the album page if it is open.
        if (_albumOpen) {
          closeLibrary();
        } else {
          top = DeckTop.queue;
          focus = DeckFocus.queue;
          notifyListeners();
        }
      default:
        break;
    }
  }

  /// Moves the top bar highlight and the page follows it: the queue button
  /// shows the queue (closing the album page), the albums button shows the
  /// cover grid, and the output button keeps whatever page is under it.
  void _selectTop(DeckTop next) {
    if (next == top) return;
    top = next;
    switch (next) {
      case DeckTop.queue:
        if (_albumOpen) {
          _albumOpen = false;
          _forgetLibrary();
        }
      case DeckTop.albums:
        if (!_albumOpen) {
          _openAlbumPage();
          library.gridCursor = 0;
        }
      case DeckTop.output:
        break;
    }
    notifyListeners();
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

  // ─── The album page ────────────────────────────────────────────────

  /// Y, or the empty queue's button: the album page covers the queue. A
  /// panel standing closes first. Reopening starts on the cover grid with
  /// its first cell — [closeLibrary] has already forgotten the last look.
  void openLibrary() {
    if (!connected || _albumOpen) return;
    if (panelOpen) closePanel();
    _openAlbumPage();
    focus = DeckFocus.library;
    top = DeckTop.albums;
    notifyListeners();
  }

  /// Puts the album page on the cover grid without touching the keys.
  void _openAlbumPage() {
    _librarySession++;
    library.reset();
    _albumOpen = true;
    _fillLibrary();
  }

  /// Y again, or B anywhere in the album page: back to the queue list,
  /// cursors and pages all forgotten.
  void closeLibrary() {
    if (!_albumOpen) return;
    _albumOpen = false;
    _forgetLibrary();
    focus = DeckFocus.queue;
    top = DeckTop.queue;
    notifyListeners();
  }

  /// Forgetting the library for a look that ends and for a replaced engine
  /// alike. The same discipline as [_forgetPanel].
  void _forgetLibrary() {
    _librarySession++;
    library.reset();
  }

  /// A top-bar tab, by touch. The queue tab shows the queue page and closes
  /// the album page; the albums tab shows the album page on the grid, or
  /// steps out of one album's song list back to the grid. The highlight
  /// lands on the tapped tab.
  void showTab(int index) {
    if (panelOpen) closePanel();
    if (index == 0) {
      if (_albumOpen) {
        _albumOpen = false;
        _forgetLibrary();
      }
      focus = DeckFocus.top;
      top = DeckTop.queue;
      notifyListeners();
      return;
    }
    if (index != 1 || !connected) return;
    if (!_albumOpen) {
      _openAlbumPage();
    } else if (library.level == DeckLibraryLevel.album) {
      library.showGrid();
      _fillLibrary();
    }
    focus = DeckFocus.top;
    top = DeckTop.albums;
    notifyListeners();
  }

  void _handleLibrary(DeckKey key) {
    switch (key) {
      case DeckKey.up:
      case DeckKey.down:
      case DeckKey.left:
      case DeckKey.right:
        _moveLibrary(key);
      case DeckKey.a:
        _activateLibrary();
      case DeckKey.b:
        // In an album's own list B goes back to the grid, where the
        // selection still stands on that album. Everywhere else it closes.
        if (library.level == DeckLibraryLevel.album) {
          library.showGrid();
          notifyListeners();
        } else {
          closeLibrary();
        }
      default:
        break;
    }
  }

  void _moveLibrary(DeckKey key) {
    if (library.level == DeckLibraryLevel.album) {
      _moveAlbumSongs(key);
    } else {
      _moveGrid(key);
    }
  }

  /// After a touch drag moved the rows out from under the selection, the
  /// first arrow key re-anchors it to the first whole row in view before it
  /// moves, so the frame is never left outside the viewport.
  void _reanchor() {
    if (!library.scrolled) return;
    library.scrolled = false;
    final index = library.reanchor?.call();
    if (index == null) return;
    if (library.level == DeckLibraryLevel.grid) {
      library.gridCursor = index;
    } else {
      library.albumCursor = index;
    }
  }

  void _moveGrid(DeckKey key) {
    _reanchor();
    library.touchIndex = null;
    final total = library.albumsTotal;
    if (total == null || total <= 0) {
      // A failed grid reads again on any direction key; an empty one that
      // is already in only asks for the page after it, as opening did.
      // ↑ still reaches the albums button.
      _fillLibrary();
      if (key == DeckKey.up) {
        focus = DeckFocus.top;
        top = DeckTop.albums;
        notifyListeners();
      }
      return;
    }
    if (key == DeckKey.up && library.gridCursor < deckGridColumns) {
      focus = DeckFocus.top;
      top = DeckTop.albums;
      notifyListeners();
      return;
    }
    final delta = switch (key) {
      DeckKey.left => -1,
      DeckKey.right => 1,
      DeckKey.up => -deckGridColumns,
      _ => deckGridColumns,
    };
    // Rows run on, so the step lands inside the last row rather than off
    // the end; a step that lands where it started is a boundary.
    final next = (library.gridCursor + delta).clamp(0, total - 1);
    if (next == library.gridCursor) return;
    // A page still on its way is not a cell to land on — and a failed one
    // reads again now that the cursor has come near it.
    if (library.albumAt(next) == null) {
      _fillLibrary();
      return;
    }
    library.gridCursor = next;
    notifyListeners();
    _fillLibrary();
  }

  void _moveAlbumSongs(DeckKey key) {
    switch (key) {
      case DeckKey.left:
      case DeckKey.right:
        _scrub(key);
      case DeckKey.up:
      case DeckKey.down:
        _reanchor();
        final page = library.albumSongs;
        final total = page?.state == DeckLibPageState.ready
            ? page!.rows.length
            : null;
        if (total == null || total <= 0) {
          // A failed list reads again on the next key. A ready empty list
          // still lets ↑ reach the albums button, like the empty grid.
          _fillLibrary();
          if (total == 0 && key == DeckKey.up) {
            focus = DeckFocus.top;
            top = DeckTop.albums;
            notifyListeners();
          }
          return;
        }
        if (key == DeckKey.up && library.albumCursor == 0) {
          focus = DeckFocus.top;
          top = DeckTop.albums;
          notifyListeners();
          return;
        }
        library.albumCursor =
            (library.albumCursor + (key == DeckKey.up ? -1 : 1)).clamp(
              0,
              total - 1,
            );
        notifyListeners();
        // A failed list reads again on the next key, like a page does.
        _fillLibrary();
      default:
        break;
    }
  }

  void _activateLibrary() {
    if (library.level == DeckLibraryLevel.album) {
      playAlbumSong();
    } else {
      openAlbumAt(library.gridCursor);
    }
  }

  /// Drills into an album, by A on the grid or by touch on its cover. The
  /// grid keeps the selection on the album, so B comes back to it; the keys
  /// land on the list either way.
  void openAlbumAt(int index) {
    final album = library.albumAt(index);
    if (album == null || album.id.isEmpty) return;
    library.gridCursor = index;
    library.scrolled = false;
    library.touchIndex = null;
    library.album = album;
    library.level = DeckLibraryLevel.album;
    library.albumCursor = 0;
    library.albumSongs = null;
    focus = DeckFocus.library;
    notifyListeners();
    _fillLibrary();
  }

  /// A pick replaces the queue, like the single screen. Success closes the
  /// album page: the snapshot that follows lands the queue's selection on
  /// the new track. `libraryChanged` leaves everything where it is and
  /// refreshes the pages on show.
  void playAlbumSong() {
    final album = library.album;
    final song = library.albumSongAt(library.albumCursor);
    if (album == null || song == null || song.id.isEmpty) return;
    unawaited(
      _command('playLibrary', {
        'kind': 'album',
        'albumId': album.id,
        'trackId': song.id,
      }),
    );
  }

  /// A row of the album's own list, by A or by touch.
  void playAlbumSongAt(int index) {
    if (library.albumSongAt(index) == null) return;
    library.albumCursor = index;
    notifyListeners();
    playAlbumSong();
  }

  /// A touch scroll stopped: pages near the viewport load even though the
  /// cursor never moved.
  void fillAround(int index) {
    if (!libraryOpen || library.level != DeckLibraryLevel.grid) return;
    library.touchIndex = index;
    _fillLibrary();
  }

  void _fillLibrary() {
    if (!libraryOpen) return;
    for (final (what, fields) in library.pending()) {
      // In flight is a state the page holds, so nothing asks for it again
      // while the read is out.
      library.markLoading(what, fields);
      unawaited(_libraryRequest(what, fields));
    }
  }

  /// One library read. Pages carry their absolute offset; a read still out
  /// is never sent again, because its page is loading. An answer that
  /// outlives its look — a closed library, a replaced engine, a drilled
  /// album already left — is dropped.
  Future<void> _libraryRequest(String what, Map<String, Object?> fields) async {
    final engine = _engine;
    if (_disposed || engine == null) return;
    final session = _librarySession;
    final loadingAlbum = library.albumSongs;
    final request = ++_request;
    Map? reply;
    try {
      final raw = await channel
          .send({
            'type': 'query',
            'engineId': engine,
            'requestId': request,
            'what': what,
            ...fields,
          })
          .timeout(_readTimeout);
      if (raw is Map) reply = raw;
    } on Exception {
      // No answer is a failed page; coming near again reads it again.
    }
    if (_disposed || engine != _engine || session != _librarySession) return;
    // A second visit to the same album has the same ID but a new page.
    if (what == 'libraryAlbumTracks' &&
        !identical(loadingAlbum, library.albumSongs)) {
      return;
    }
    final ok =
        reply != null && reply['requestId'] == request && reply['ok'] == true;
    if (ok && reply['data'] is Map) {
      final data = reply['data'] as Map;
      // An album's own list echoes the album id: only its own album's
      // answer lands.
      if (what != 'libraryAlbumTracks' ||
          data['albumId'] == library.album?.id) {
        library.accept(what, data);
      }
    } else if (what != 'libraryAlbumTracks' ||
        fields['albumId'] == library.album?.id) {
      library.fail(what, fields);
    }
    notifyListeners();
  }

  /// One artwork read. A failure — no answer, a replaced engine — is no
  /// picture, and [CoverArt] draws its own.
  Future<Uint8List?> loadArtwork(String trackId, int size) async {
    final engine = _engine;
    if (_disposed || engine == null) return null;
    final request = ++_request;
    try {
      final raw = await channel
          .send({
            'type': 'query',
            'engineId': engine,
            'requestId': request,
            'what': 'libraryArtwork',
            'trackId': trackId,
            'size': size,
            // Artwork reads are bulk; the host does not log them.
            'poll': true,
          })
          .timeout(_readTimeout);
      if (_disposed || engine != _engine) return null;
      if (raw is Map && raw['requestId'] == request && raw['ok'] == true) {
        final bytes = (raw['data'] as Map?)?['bytes'];
        return bytes is Uint8List ? bytes : null;
      }
    } on Exception {
      // No answer is no picture.
    }
    return null;
  }

  /// Opens the panel over whatever page is showing. Closing it returns the
  /// keys to the top bar's output button; the page underneath is untouched.
  void openPanel() {
    if (!connected || panelOpen) return;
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
    focus = DeckFocus.top;
    top = DeckTop.output;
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

  /// 替上屏翻一页静态歌词：-1 向上（往前），1 向下（往后）。
  void pageLyrics(int direction) {
    if (!lyricsStatic || (direction != -1 && direction != 1)) return;
    unawaited(_command('lyricScroll', {'direction': direction}));
  }

  /// The mode the main engine last reported, and whether it can be cycled.
  PlayMode get playMode => anchor.value?.playMode ?? PlayMode.loopAll;
  bool get canCycleMode =>
      connected && hasTrack && anchor.value?.canCycleMode == true;

  /// Asks the main engine to step to its next play mode. The icon never
  /// guesses: it changes when the snapshot carrying the new mode comes back.
  void cycleMode() {
    if (!canCycleMode) return;
    unawaited(_command('cyclePlayMode'));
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
    final albumPage = library.albumSongs;
    final exclusive = _exclusive;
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
          .timeout(duoCommandTimeout);
      if (response is! Map ||
          response['requestId'] != request ||
          response['ok'] != true) {
        error = switch (response is Map ? response['error'] : null) {
          'queueChanged' => DeckNotice.queueChanged,
          'timeout' => DeckNotice.timeout,
          'libraryChanged' => DeckNotice.libraryChanged,
          _ => DeckNotice.actionFailed,
        };
      }
    } on Exception {
      error = DeckNotice.timeout;
    }
    if (_disposed || engine != _engine) return;
    if (action == 'playLibrary' && !identical(albumPage, library.albumSongs)) {
      return;
    }
    if (action == 'setExclusive' && !identical(exclusive, _exclusive)) return;
    if (pending != null) {
      if (!identical(pending, _toggle)) return;
      if (error == null) {
        pending.accepted = true;
        _checkToggle();
      } else {
        _clearToggle();
      }
    }
    if (error == null) {
      if (action == 'playLibrary') closeLibrary();
      return;
    }
    if (action == 'refresh') failed = true;
    if (action == 'seek') _resetSeek();
    if (action == 'setExclusive') _clearExclusive();
    if (error == DeckNotice.libraryChanged && libraryOpen) {
      // The catalog changed under the pick: say so, void the pages on
      // show, and read them again.
      library.refresh();
      _fillLibrary();
    }
    // The pager closed while the request was out: the refusal is the
    // echo of a page the upper screen will never take, not a failure
    // worth interrupting for.
    if (action == 'lyricScroll' && !lyricsStatic) return;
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
