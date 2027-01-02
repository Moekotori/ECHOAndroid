import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:echo_mobile/features/duo/deck_controller.dart';
import 'package:echo_mobile/features/duo/deck_library.dart';
import 'package:echo_mobile/features/duo/duo_console.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart' show duoBridge;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The deck listens and speaks on the one production bridge.
final _bridge = duoBridge;

/// A one-by-one PNG, so an artwork answer decodes into a real image.
final _png = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  ),
);

/// The grid row stride (cell plus the gap), for the re-anchor arithmetic.
const _gridStride = 200.0;

Map<String, Object?> _queue(int? current, {int count = 3}) => {
  'type': 'queueSnapshot',
  'revision': 7,
  'currentIndex': current,
  'items': [
    for (var index = 0; index < count; index++)
      {
        'id': 'track-$index',
        'title': 'Track $index',
        'artist': 'Artist',
        'durationMs': 180000,
      },
  ],
};

Map<String, Object?> _anchor(int? current, {int seq = 1}) => {
  'type': 'playback',
  'seq': seq,
  'revision': 7,
  'currentIndex': current,
  'positionMs': 30000,
  'durationMs': 180000,
  'playing': true,
  'buffering': false,
  'playIntent': true,
  'speed': 1.0,
  'hasTrack': current != null,
  'canSeek': current != null,
  'hasNext': current != null,
  'hasPrevious': current != null,
};

/// The lower screen as the device runs it: the production console on its
/// own channel, with the host replaced by a recorder that answers library
/// reads from a catalog of [albums].
class _Deck {
  _Deck(this.tester);

  final WidgetTester tester;

  /// Everything the deck sent the host, `ready` excepted.
  final messages = <Map>[];

  /// Offsets of the pages the host answers with a failure. Cleared by the
  /// test when the moment for the retry has come.
  final failAlbumPages = <int>{};
  bool failAlbumTracks = false;

  /// What an artwork read answers with. Null says the album has no cover.
  Uint8List? artworkBytes = _png;

  /// How a command is answered. Null answers `ok`.
  Map<String, Object?> Function(Map command)? commandReply;

  /// While set, a page read waits on this instead of being answered. Only
  /// the page at [holdOffset] waits, so the rest of the grid still loads.
  /// The request it swallowed is kept, so the answer can carry it back.
  Completer<Object?>? holdPage;
  int holdOffset = 0;
  int? heldPageRequest;

  /// While set, one album's track read waits on this instead of being
  /// answered. Only [holdAlbumId] waits, so the album left for next loads.
  Completer<Object?>? holdAlbumTracks;
  String? holdAlbumId;
  int? heldAlbumTracksRequest;

  /// While set, a command waits on this instead of being answered.
  Completer<Object?>? holdCommand;

  int albums = 0;
  int albumTrackCount = 8;

  /// A prefix for the album ids, so a test can own its covers while the
  /// `CoverImage` caches live across tests.
  String idPrefix = '';

  /// Every artwork read the grid made.
  final artworkReads = <Map>[];

  static Future<_Deck> open(WidgetTester tester) async {
    final ui = _Deck(tester);
    await ui._mount();
    return ui;
  }

  Future<void> _mount() async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(_bridge, (raw) async {
      final message = raw as Map;
      if (message['type'] == 'ready') return 1;
      messages.add(message);
      if (message['type'] == 'query') {
        final held = holdPage;
        final offset = message['offset'];
        if (held != null &&
            offset == holdOffset &&
            message['what'] == 'libraryAlbums') {
          heldPageRequest = message['requestId'] as int;
          return held.future;
        }
        final heldAlbum = holdAlbumTracks;
        if (heldAlbum != null &&
            message['what'] == 'libraryAlbumTracks' &&
            message['albumId'] == holdAlbumId) {
          heldAlbumTracksRequest = message['requestId'] as int;
          return heldAlbum.future;
        }
        return _answer(message);
      }
      final held = holdCommand;
      if (held != null) return held.future;
      return commandReply?.call(message) ??
          {'ok': true, 'requestId': message['requestId']};
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(_bridge, null),
    );
    await tester.pumpWidget(const DuoConsole());
    await tester.pump();
    await send({'type': 'locale', 'tag': 'zh'});
  }

  Map<String, Object?> _answer(Map query) {
    switch (query['what']) {
      case 'libraryAlbums':
        final offset = query['offset'] as int;
        if (failAlbumPages.contains(offset)) return _no(query);
        return _page(
          query,
          offset,
          query['limit'] as int,
          (i) => {
            'id': '${idPrefix}a$i',
            'title': 'Album $i',
            'artist': 'Artist ${i % 3}',
            'trackCount': albumTrackCount,
            if (i % 4 != 3) 'coverId': '${idPrefix}t$i',
          },
          albums,
        );
      case 'libraryAlbumTracks':
        if (failAlbumTracks) return _no(query);
        final albumId = query['albumId'] as String;
        return {
          'requestId': query['requestId'],
          'ok': true,
          'error': null,
          'data': {
            'albumId': albumId,
            'total': albumTrackCount,
            'items': [
              for (var i = 0; i < albumTrackCount; i++)
                {
                  'id': '$albumId-t$i',
                  'title': 'Track $i',
                  'artist': 'Artist ${i % 2}',
                  'durationMs': 200000,
                  'favorite': false,
                  'trackNumber': i + 1,
                  'discNumber': 1,
                },
            ],
          },
        };
      case 'libraryArtwork':
        artworkReads.add(query);
        return {
          'requestId': query['requestId'],
          'ok': true,
          'error': null,
          'data': {'bytes': artworkBytes},
        };
    }
    // The panel's reads: an answer without a payload is a normal "nothing
    // playing", which is all these tests need of it.
    return {
      'requestId': query['requestId'],
      'ok': true,
      'error': null,
      'data': null,
    };
  }

  Map<String, Object?> _page(
    Map query,
    int offset,
    int limit,
    Map<String, Object?> Function(int) row,
    int total,
  ) => {
    'requestId': query['requestId'],
    'ok': true,
    'error': null,
    'data': {
      'total': total,
      'offset': offset,
      'items': [
        for (var i = offset; i < math.min(offset + limit, total); i++) row(i),
      ],
    },
  };

  Map<String, Object?> _no(Map query) => {
    'requestId': query['requestId'],
    'ok': false,
    'error': 'failed',
    'data': null,
  };

  /// Host → deck, then a frame.
  Future<void> send(Map<String, Object?> data) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _bridge.name,
      _bridge.codec.encodeMessage({'engineId': 1, ...data}),
      (_) {},
    );
    await tester.pump();
  }

  /// A gamepad key, down, any repeats, and up.
  Future<void> press(String key, {int repeat = 0}) async {
    for (final phase in ['down', ...List.filled(repeat, 'repeat'), 'up']) {
      await send({'type': 'key', 'key': key, 'phase': phase});
    }
  }

  /// Two frames: enough for an answer that came back during the first.
  Future<void> settle() async {
    await tester.pump();
    await tester.pump();
  }

  /// A queue and a matching anchor: three tracks unless said so.
  Future<void> load({int? current = 0, int count = 3}) async {
    await send(_queue(current, count: count));
    await send(_anchor(current));
    await settle();
  }

  Future<void> output({
    String device = 'KA17',
    String mode = '独占',
    String? format = '24 bit / 96 kHz',
    bool usb = true,
  }) => send({
    'type': 'output',
    'device': device,
    'mode': mode,
    'format': format,
    'usb': usb,
    'exclusive': usb,
  });

  /// The library open on the albums tab, its first cell selected, the first
  /// two pages in.
  Future<void> openLibrary({bool queue = true}) async {
    if (queue) await load();
    await press('Y');
    await settle();
  }

  Finder get library => find.byKey(const ValueKey('duo-library'));
  Finder get chip => find.byKey(const ValueKey('duo-output-chip'));
  Finder get grid => find.byKey(const ValueKey('duo-lib-grid'));
  Finder albumCell(int index) => find.byKey(ValueKey('duo-lib-album-$index'));
  Finder albumSongRow(int index) =>
      find.byKey(ValueKey('duo-lib-album-song-$index'));
  Finder tab(int index) =>
      find.byKey(ValueKey('duo-lib-tab-${['queue', 'albums'][index]}'));
  Finder row(int index) => find.byKey(ValueKey('duo-queue-row-$index'));

  /// A cell or row that was never built (a grid only instantiates what the
  /// viewport stands on) is as good as unselected.
  bool _selected(Finder finder) =>
      finder.evaluate().isNotEmpty &&
      tester.widget<Semantics>(finder).properties.selected == true;

  bool cellSelected(int index) => _selected(albumCell(index));
  bool albumSongSelected(int index) => _selected(albumSongRow(index));
  bool tabSelected(int index) => _selected(
    find.descendant(of: tab(index), matching: find.byType(Semantics)).first,
  );
  bool chipSelected() => _selected(chip);
  bool rowSelected(int index) => _selected(row(index));

  Iterable<Map> get queries => messages.where((m) => m['type'] == 'query');
  Iterable<Map> get commands => messages.where((m) => m['type'] != 'query');

  Iterable<Map> albumQueries([int? offset]) => queries.where(
    (m) =>
        m['what'] == 'libraryAlbums' &&
        (offset == null || m['offset'] == offset),
  );

  Map get lastCommand => commands.last;
}

/// A `DeckController` on its own, for what reads better off the controller:
/// the wire shapes and a replaced engine.
class _Bare {
  _Bare(this.tester, String channel)
    : deck = DeckController(
        channel: BasicMessageChannel<Object?>(channel, StandardMessageCodec()),
      ) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(deck.channel, (raw) async {
      final message = raw as Map;
      if (message['type'] == 'ready') return engineId;
      sent.add(message);
      return answer(message);
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(deck.channel, null),
    );
    addTearDown(deck.dispose);
  }

  /// The id the next `ready` answers with. Raising it is how a test replaces
  /// the engine.
  int engineId = 1;

  final WidgetTester tester;
  final DeckController deck;

  /// Everything the deck sent the host, `ready` excepted.
  final sent = <Map>[];

  Map<String, Object?> Function(Map message) answer = (message) => {
    'ok': true,
    'requestId': message['requestId'],
  };

  Future<void> open() async {
    await deck.connect();
    await deck.receive({'engineId': 1, ..._queue(0)});
    await deck.receive({'engineId': 1, ..._anchor(0)});
  }

  Iterable<Map> get queries => sent.where((m) => m['type'] == 'query');
  Iterable<Map> get commands => sent.where((m) => m['type'] != 'query');
}

/// A host answer with a small catalog: four albums, each with eight tracks.
Map<String, Object?> _hostAnswer(Map message) {
  switch (message['what']) {
    case 'libraryAlbums':
      final offset = message['offset'] as int;
      return {
        'ok': true,
        'requestId': message['requestId'],
        'data': {
          'total': 4,
          'offset': offset,
          'items': [
            for (var i = offset; i < math.min(offset + 60, 4); i++)
              {
                'id': 'a$i',
                'title': 'Album $i',
                'artist': 'Artist',
                'trackCount': 8,
              },
          ],
        },
      };
    case 'libraryAlbumTracks':
      final albumId = message['albumId'] as String;
      return {
        'ok': true,
        'requestId': message['requestId'],
        'data': {
          'albumId': albumId,
          'total': 8,
          'items': [
            for (var i = 0; i < 8; i++)
              {
                'id': '$albumId-t$i',
                'title': 'Track $i',
                'artist': 'Artist',
                'durationMs': 200000,
                'favorite': false,
              },
          ],
        },
      };
  }
  return {'ok': true, 'requestId': message['requestId']};
}

void main() {
  test(
    'scrolling backwards loads the visible page even with a distant cursor',
    () {
      final library = DeckLibrary()
        ..gridCursor = 600
        ..touchIndex = 180;
      final offsets = library.pending().map((read) => read.$2['offset']);
      expect(offsets, contains(180));
    },
  );

  testWidgets('reopening the same album ignores the first read timeout', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    ui.holdAlbumId = 'a0';
    ui.holdAlbumTracks = Completer<Object?>();
    await ui.openLibrary();
    await ui.press('A');
    expect(ui.heldAlbumTracksRequest, isNotNull);
    await ui.press('B');
    ui.holdAlbumTracks = null;
    await ui.press('A');
    await ui.settle();
    expect(ui.albumSongRow(0), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await ui.settle();
    expect(ui.albumSongRow(0), findsOneWidget);
    expect(find.text('读取失败'), findsNothing);
  });

  testWidgets('a late pick cannot close a different album', (tester) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    await ui.openLibrary();
    await ui.press('A');
    await ui.settle();
    final held = Completer<Object?>();
    ui.holdCommand = held;
    await ui.press('A');
    final pick = ui.lastCommand;
    await ui.press('B');
    await ui.press('right');
    await ui.press('A');
    await ui.settle();
    expect(ui.albumSongRow(0), findsOneWidget);
    held.complete({'ok': true, 'requestId': pick['requestId']});
    await ui.settle();
    expect(ui.albumSongRow(0), findsOneWidget);
  });

  testWidgets(
    'Y opens the library, closes onto the queue, and reopens at the start',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 26;
      await ui.openLibrary();
      expect(ui.library, findsOneWidget);
      expect(ui.cellSelected(0), isTrue);
      expect(
        find.textContaining('A 进入'),
        findsOneWidget,
        reason: 'The grid hint tells the album keys',
      );

      for (var i = 0; i < 3; i++) {
        await ui.press('right');
      }
      expect(ui.cellSelected(3), isTrue, reason: '→ moves one cell at a time');
      await ui.press('Y');
      expect(ui.library, findsNothing);
      expect(ui.rowSelected(0), isTrue, reason: 'Closing lands on the queue');
      await ui.press('Y');
      await ui.settle();
      expect(ui.library, findsOneWidget);
      expect(
        ui.cellSelected(0),
        isTrue,
        reason: 'Reopening restores the albums tab and its first cell',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('the grid moves within its bounds and reaches the tabs', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 10;
    await ui.openLibrary();

    await ui.press('right', repeat: 3); // four cells along: stops at 4
    expect(ui.cellSelected(4), isTrue);
    await ui.press('down', repeat: 2); // down two rows
    expect(ui.cellSelected(12), isFalse, reason: 'Ten albums only');
    expect(ui.cellSelected(9), isTrue, reason: 'Clamped to the last cell');
    await ui.press('down');
    expect(ui.cellSelected(9), isTrue, reason: 'The last row stops');
    await ui.press('left');
    expect(ui.cellSelected(8), isTrue);
    await ui.press('up');
    expect(ui.cellSelected(4), isTrue);
    // Rows 0 to 3 are the first row: ↑ from there reaches the tabs.
    await ui.press('up', repeat: 2);
    expect(ui.cellSelected(0), isFalse);
    expect(
      ui.tabSelected(1),
      isTrue,
      reason: 'The first row ↑ reaches the top bar',
    );
    expect(
      find.textContaining('切换按钮'),
      findsOneWidget,
      reason: 'The hint follows the top bar',
    );
    await ui.press('down');
    expect(ui.cellSelected(0), isTrue, reason: '↓ returns to the grid');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'the top bar is one row: buttons move, the page follows, ends stop',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 26;
      await ui.load();
      expect(ui.library, findsNothing);
      await ui.press('up'); // first queue row ↑ lands on the queue button
      expect(ui.tabSelected(0), isTrue);
      expect(ui.chipSelected(), isFalse, reason: 'Not straight to the chip');
      expect(find.textContaining('进入队列'), findsOneWidget);
      await ui.press('left'); // left end: stays
      expect(ui.tabSelected(0), isTrue);
      await ui.press('right'); // albums button: the grid page follows
      await ui.settle();
      expect(ui.tabSelected(1), isTrue);
      expect(ui.grid, findsOneWidget);
      expect(find.textContaining('进入专辑'), findsOneWidget);
      await ui.press('right'); // output button: the album page stays under it
      expect(ui.chipSelected(), isTrue);
      expect(
        ui.grid,
        findsOneWidget,
        reason: 'The chip does not change the page',
      );
      await ui.press('right'); // right end: stays
      expect(ui.chipSelected(), isTrue);
      expect(find.textContaining('输出信息'), findsOneWidget);
      await ui.press('down'); // enters the page under the chip
      expect(ui.cellSelected(0), isTrue);
      await ui.press('up'); // back onto the albums button
      expect(ui.tabSelected(1), isTrue);
      await ui.press('left'); // queue page shows, the keys stay on its button
      expect(ui.library, findsNothing);
      expect(ui.tabSelected(0), isTrue);
      expect(
        ui.rowSelected(0),
        isFalse,
        reason: 'The keys stay on the top bar',
      );
      await ui.press('down'); // ↓ enters the queue list
      expect(ui.rowSelected(0), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an album list ↑ returns to the albums button and the chip keeps the page',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 8;
      await ui.openLibrary();
      await ui.press('A'); // drill into Album 0
      await ui.settle();
      expect(ui.albumSongRow(0), findsOneWidget);
      await ui.press('up'); // first row ↑ -> albums button, list stays visible
      expect(ui.tabSelected(1), isTrue);
      expect(
        ui.albumSongRow(0),
        findsOneWidget,
        reason: 'The list stays under the button',
      );
      await ui.press('down'); // ↓ returns into the list where it stood
      expect(ui.albumSongSelected(0), isTrue);
      await ui.press('up');
      await ui.press('right'); // output button
      expect(ui.chipSelected(), isTrue);
      expect(
        ui.albumSongRow(0),
        findsOneWidget,
        reason: 'The chip keeps the page',
      );
      await ui.press('A'); // opens the panel over it
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsOneWidget);
      await ui.press('B'); // closes the panel back onto the output button
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsNothing);
      expect(ui.chipSelected(), isTrue);
      expect(ui.albumSongRow(0), findsOneWidget);
      await ui.press('left');
      expect(ui.tabSelected(1), isTrue);
      await ui.press('B'); // B on a top button returns to the queue list
      expect(ui.library, findsNothing);
      expect(ui.rowSelected(0), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('pages load around the cursor and never twice', (tester) async {
    final ui = await _Deck.open(tester);
    ui.albums = 130;
    ui.holdOffset = 60;
    ui.holdPage = Completer<Object?>();
    await ui.openLibrary();
    // The first answer came before the hold; the prefetch of page 1 waits.
    expect(ui.albumQueries(0), hasLength(1));
    expect(ui.albumQueries(60), hasLength(1), reason: 'One page ahead loads');
    expect(ui.albumQueries(120), isEmpty);

    // Down fifteen ↓ steps: the cursor stops at the last cell of page 0,
    // because page 1 is still out and a cursor never lands in a page it
    // cannot see.
    await ui.press('down', repeat: 14);
    await ui.settle();
    expect(ui.cellSelected(56), isTrue);
    expect(
      ui.albumQueries(120),
      isEmpty,
      reason: 'Page 2 waits until the cursor comes near it',
    );
    expect(ui.albumQueries(60), hasLength(1), reason: 'In flight, not resent');
    await ui.press('right');
    await ui.press('down');
    await ui.settle();
    expect(ui.albumQueries(120), isEmpty);
    expect(ui.albumQueries(60), hasLength(1));
    expect(
      ui.cellSelected(57),
      isTrue,
      reason: 'A page in flight is not a cell to land on',
    );

    // The hold lets go: page 1 lands, and the cell under the cursor is real.
    ui.holdPage!.complete({
      'requestId': ui.heldPageRequest,
      'ok': true,
      'error': null,
      'data': {
        'total': 130,
        'offset': 60,
        'items': [
          for (var i = 60; i < 120; i++)
            {
              'id': 'a$i',
              'title': 'Album $i',
              'artist': 'Artist',
              'trackCount': 8,
              'coverId': 't$i',
            },
        ],
      },
    });
    await ui.settle();
    expect(find.text('Album 56'), findsOneWidget);

    // Sixteen ↓ more: across page 1 and onto page 2 — from 57 the sixteen
    // steps land on 121, whose page was prefetched and ready.
    await ui.press('down', repeat: 15);
    await ui.settle();
    expect(
      ui.albumQueries(120),
      hasLength(1),
      reason: 'Page 2 reads as the cursor nears',
    );
    expect(ui.albumQueries(60), hasLength(1), reason: 'Never resent');
    expect(ui.cellSelected(121), isTrue);
    expect(find.text('Album 120'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cells and rows whose page is out are quiet placeholders', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 130;
    ui.failAlbumPages.add(120); // page 2 fails its first read
    ui.holdOffset = 60;
    ui.holdPage = Completer<Object?>();
    await ui.openLibrary();
    await ui.press('down', repeat: 14); // onto the first cell of page 1
    await ui.settle();
    expect(ui.albumCell(60), findsOneWidget);
    expect(
      find.descendant(of: ui.albumCell(60), matching: find.text('Album 60')),
      findsNothing,
      reason: 'No name until the page is in',
    );
    ui.holdPage!.complete({
      'requestId': ui.heldPageRequest,
      'ok': true,
      'error': null,
      'data': {
        'total': 130,
        'offset': 60,
        'items': [
          for (var i = 60; i < 120; i++)
            {
              'id': 'a$i',
              'title': 'Album $i',
              'artist': 'Artist',
              'trackCount': 8,
            },
        ],
      },
    });
    await ui.settle();
    expect(find.text('Album 60'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A drills into an album and B returns to the grid on it', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    await ui.openLibrary();
    await ui.press('right', repeat: 1);
    await ui.press('A');
    await ui.settle();

    expect(
      find.text('Album 2 · Artist 2 · 8 首'),
      findsOneWidget,
      reason: 'The head row names the album, the artist and the count',
    );
    expect(ui.albumSongSelected(0), isTrue);
    expect(
      find.textContaining('B 回专辑'),
      findsOneWidget,
      reason: 'The album list hint says where B goes',
    );

    await ui.press('down');
    expect(ui.albumSongSelected(1), isTrue);
    await ui.press('B');
    expect(ui.albumCell(2), findsOneWidget, reason: 'B is back on the grid');
    expect(
      ui.cellSelected(2),
      isTrue,
      reason: 'The selection stayed on the album it left',
    );

    // Touch drills in as well.
    await tester.tap(ui.albumCell(5));
    await ui.settle();
    expect(find.text('Album 5 · Artist 2 · 8 首'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the album list seeks with ←→ and plays with the album payload', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    await ui.openLibrary();
    await ui.press('right', repeat: 1);
    await ui.press('A');
    await ui.settle();
    await ui.press('down');

    await ui.press('left');
    await ui.settle();
    expect(
      ui.commands.where((m) => m['action'] == 'seek'),
      hasLength(1),
      reason: '← on a song list scrubs',
    );

    await ui.press('A');
    await ui.settle();
    expect(ui.lastCommand['action'], 'playLibrary');
    expect(ui.lastCommand['kind'], 'album');
    expect(ui.lastCommand['albumId'], 'a2');
    expect(ui.lastCommand['trackId'], 'a2-t1');
    expect(ui.library, findsNothing, reason: 'A pick closes the library');
    expect(ui.rowSelected(0), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a pick that fails with libraryChanged stays and refreshes', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    await ui.openLibrary();
    await ui.press('right', repeat: 1);
    await ui.press('A');
    await ui.settle();
    ui.commandReply = (command) => {
      'ok': false,
      'requestId': command['requestId'],
      'error': 'libraryChanged',
    };
    await ui.press('A');
    await ui.settle();

    expect(ui.library, findsOneWidget, reason: 'A failed pick stays');
    expect(ui.albumSongSelected(0), isTrue, reason: 'Where the pick was made');
    expect(find.textContaining('曲库有变化'), findsOneWidget);
    expect(
      ui.queries.where((m) => m['what'] == 'libraryAlbumTracks'),
      hasLength(2),
      reason: 'The album list reads again',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('touch plays a row, opens a cover and works the tabs', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    await ui.openLibrary();

    await tester.tap(ui.albumCell(1));
    await ui.settle();
    expect(find.text('Album 1 · Artist 1 · 8 首'), findsOneWidget);
    await tester.tap(ui.albumSongRow(3));
    await ui.settle();
    expect(ui.lastCommand['action'], 'playLibrary');
    expect(ui.lastCommand['kind'], 'album');
    expect(ui.lastCommand['trackId'], 'a1-t3');

    // The pick answered ok: the library is gone.
    expect(ui.library, findsNothing);
    // Touch the albums tab from the queue: the grid opens, button lit.
    await tester.tap(ui.tab(1));
    await ui.settle();
    expect(ui.grid, findsOneWidget, reason: 'Touch opens the album page');
    expect(ui.tabSelected(1), isTrue);
    // Into an album, then the albums tab again steps back to the grid.
    await tester.tap(ui.albumCell(0));
    await ui.settle();
    expect(ui.albumSongRow(0), findsOneWidget);
    await tester.tap(ui.tab(1));
    await ui.settle();
    expect(
      ui.grid,
      findsOneWidget,
      reason: 'The albums tab returns to the grid',
    );
    expect(ui.tabSelected(1), isTrue);
    // The queue tab closes the page and lands on its button.
    await tester.tap(ui.tab(0));
    await ui.settle();
    expect(ui.library, findsNothing, reason: 'The queue tab shows the queue');
    expect(ui.tabSelected(0), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('after a touch drag the next arrow key re-anchors first', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 130;
    await ui.openLibrary();
    await ui.settle();

    final origin = tester.getTopLeft(ui.grid);
    await tester.dragFrom(
      origin + const Offset(300, 220),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();

    final position = tester
        .state<ScrollableState>(
          find.descendant(of: ui.grid, matching: find.byType(Scrollable)),
        )
        .position;
    final firstRow = (position.pixels / _gridStride).ceil();
    expect(firstRow, greaterThan(0), reason: 'The drag moved the grid');

    await ui.press('down');
    expect(
      ui.cellSelected(firstRow * 4 + 4),
      isTrue,
      reason: 'Re-anchored to the first whole row, then moved',
    );
    // And an ordinary move afterwards behaves normally.
    await ui.press('up');
    expect(ui.cellSelected(firstRow * 4), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('X, L1 and R1 stay global inside the library', (tester) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    await ui.openLibrary();
    final commandsBefore = ui.commands.length;

    await ui.press('X');
    await ui.settle();
    expect(ui.commands.last['action'], 'toggle');
    expect(ui.cellSelected(0), isTrue, reason: 'The selection did not move');
    await ui.press('L1');
    await ui.press('R1');
    await ui.settle();
    final sent = ui.commands.toList();
    expect(sent[commandsBefore + 1]['action'], 'previous');
    expect(sent[commandsBefore + 2]['action'], 'next');
    expect(ui.library, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an empty queue opens the library from its button', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 4;
    await ui.load(current: null, count: 0);
    await tester.tap(find.text('按 Y 或点此去专辑选歌'));
    await ui.settle();
    expect(ui.library, findsOneWidget);
    expect(ui.cellSelected(0), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'the panel over the album page returns to the output button with the page intact',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 4;
      await ui.load();
      await ui.output();
      await ui.openLibrary(); // album grid, keys in the grid
      await ui.press('up'); // albums button
      await ui.press('right'); // output button; the grid stays
      expect(ui.chipSelected(), isTrue);
      expect(ui.grid, findsOneWidget);
      await ui.press('A'); // the panel opens over it
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsOneWidget);
      expect(ui.library, findsNothing, reason: 'The panel covers the page');

      // Y closes the panel and opens the album page fresh on the grid.
      await ui.press('Y');
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsNothing);
      expect(ui.grid, findsOneWidget);
      expect(ui.cellSelected(0), isTrue, reason: 'Y lands inside the grid');

      // Grid -> albums button -> output button -> panel; B closes the panel
      // onto the output button and the page underneath is still there.
      await ui.press('up');
      await ui.press('right');
      await ui.press('A');
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsOneWidget);
      await ui.press('B');
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsNothing);
      expect(
        ui.chipSelected(),
        isTrue,
        reason: 'Closing returns to the output button',
      );
      expect(ui.grid, findsOneWidget, reason: 'The album page was kept');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a replaced engine forgets the library and lands on the queue', (
    tester,
  ) async {
    final host = _Bare(tester, 'test/duo_library_engine');
    await host.open();
    host.answer = _hostAnswer;

    host.deck.openLibrary();
    await host.tester.pump();
    host.deck.openAlbumAt(2);
    await host.tester.pump();
    expect(host.deck.libraryOpen, isTrue);
    expect(host.deck.library.album?.id, 'a2');

    host.engineId = 2;
    await host.deck.connect();
    expect(host.deck.libraryOpen, isFalse);
    expect(host.deck.focus, DeckFocus.queue);
    expect(host.deck.library.album, isNull);
    expect(host.deck.library.albumsTotal, isNull);

    // Reopening starts over on the albums tab, and asks the new engine.
    host.deck.openLibrary();
    await host.tester.pump();
    expect(host.deck.library.albumsTotal, 4, reason: 'Fresh pages');
    expect(host.deck.library.gridCursor, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the wire asks for pages the way the engine expects', (
    tester,
  ) async {
    final host = _Bare(tester, 'test/duo_library_wire');
    await host.open();
    host.answer = _hostAnswer;
    host.deck.openLibrary();
    await host.tester.pump();

    final pageReads = host.queries
        .where((m) => m['what'] == 'libraryAlbums')
        .toList();
    expect(pageReads, hasLength(2), reason: 'The cursor page and one ahead');
    expect(pageReads[0]['offset'], 0);
    expect(pageReads[0]['limit'], DeckLibrary.albumPageSize);
    expect(pageReads[1]['offset'], DeckLibrary.albumPageSize);

    // A pick sends the album kind with both ids.
    host.deck.openAlbumAt(1);
    await host.tester.pump();
    host.deck.playAlbumSong();
    await host.tester.pump();
    final pick = host.commands.last;
    expect(pick['type'], 'command');
    expect(pick['action'], 'playLibrary');
    expect(pick['kind'], 'album');
    expect(pick['albumId'], 'a1');
    expect(pick['trackId'], 'a1-t0');

    // An artwork read carries the size and stays quiet in the host log.
    await host.deck.loadArtwork('t1', 320);
    final art = host.queries.where((m) => m['what'] == 'libraryArtwork').single;
    expect(art['trackId'], 't1');
    expect(art['size'], 320);
    expect(art['poll'], true, reason: 'The host does not log artwork');
    expect(tester.takeException(), isNull);
  });

  testWidgets('covers read their bytes through the bridge, once per cover', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 16;
    ui.idPrefix = 'art-'; // own ids: the cover cache lives across tests
    await ui.openLibrary();
    await ui.settle();
    await ui.settle();

    // Eight cells stand in view; all but every fourth album has a cover.
    expect(ui.artworkReads, isNotEmpty);
    final asked = ui.artworkReads.map((m) => m['trackId']).toSet();
    expect(asked.contains('art-t0'), isTrue);
    expect(asked.contains('art-t3'), isFalse, reason: 'No id, no read');
    expect(
      ui.artworkReads.where((m) => m['trackId'] == 'art-t0'),
      hasLength(1),
    );
    expect(ui.artworkReads.every((m) => m['size'] == 320), isTrue);

    // Moving the selection builds no new cells: nothing new is asked.
    final before = ui.artworkReads.length;
    await ui.press('right');
    await ui.settle();
    expect(ui.artworkReads.length, before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed album list asks again and its rows arrive', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    ui.failAlbumTracks = true;
    await ui.openLibrary();
    await ui.press('A'); // into album 0
    await ui.settle();
    expect(find.text('读取失败'), findsOneWidget);

    ui.failAlbumTracks = false;
    await ui.press('down');
    await ui.settle();
    expect(
      ui.queries.where((m) => m['what'] == 'libraryAlbumTracks'),
      hasLength(2),
      reason: 'The list read again on the next key',
    );
    expect(
      find.descendant(of: ui.albumSongRow(0), matching: find.text('Track 0')),
      findsOneWidget,
      reason: 'The queue underneath has a Track 0 as well',
    );
    expect(ui.albumSongSelected(0), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed album page reads again when the cursor comes near', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 130;
    ui.failAlbumPages.add(120);
    await ui.openLibrary();
    // Twenty-nine ↓ steps: onto the last row of page 1, whose next cell
    // belongs to the failed page 2 and is not a cell to land on.
    await ui.press('down', repeat: 29);
    await ui.settle();
    expect(ui.cellSelected(116), isTrue);
    expect(
      ui.albumQueries(120),
      hasLength(greaterThan(1)),
      reason: 'A failed page reads again while the cursor stands near it',
    );
    expect(
      find.text('读取失败'),
      findsWidgets,
      reason: 'The failed cells say so on screen',
    );

    // The fault clears: one step asks the failed page again, and the next
    // step lands the cursor on it.
    final reads = ui.albumQueries(120).length;
    ui.failAlbumPages.remove(120);
    await ui.press('down');
    await ui.settle();
    expect(
      ui.albumQueries(120),
      hasLength(reads + 1),
      reason: 'The fault cleared, the page read again',
    );
    await ui.press('down');
    await ui.settle();
    expect(ui.cellSelected(120), isTrue);
    expect(find.text('Album 120'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a timed-out grid reads again on any arrow key', (tester) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    ui.holdOffset = 0;
    ui.holdPage = Completer<Object?>();
    await ui.openLibrary();
    await tester.pump(const Duration(seconds: 4));
    await ui.settle();
    expect(ui.albumQueries(0), hasLength(1));
    expect(find.text('读取失败'), findsOneWidget);

    await ui.press('down');
    await ui.settle();
    expect(
      ui.albumQueries(0),
      hasLength(2),
      reason: 'A failed grid reads again on a direction key, not only ↑',
    );
    // Let the retry time out too, so no timer outlives the test.
    await tester.pump(const Duration(seconds: 4));
    await ui.settle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'the albums tab tapped from the panel closes it and stops its poll',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 4;
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsOneWidget);
      final polls = ui.queries.where((m) => m['what'] == 'signalPath').length;

      await tester.tap(ui.tab(1));
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsNothing);
      expect(ui.grid, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await ui.settle();
      expect(
        ui.queries.where((m) => m['what'] == 'signalPath'),
        hasLength(polls),
        reason: 'The panel poll stopped when the tab closed the panel',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a late album list failure does not clobber the album now open', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    ui.holdAlbumId = 'a0';
    ui.holdAlbumTracks = Completer<Object?>();
    await ui.openLibrary();
    await ui.press('A'); // into album 0, its list waits
    await ui.settle();
    await ui.press('B'); // back to the grid
    await ui.press('right');
    await ui.press('A'); // into album 1, its list answers
    await ui.settle();
    expect(ui.albumSongRow(0), findsOneWidget);
    expect(
      find.descendant(of: ui.albumSongRow(0), matching: find.text('Track 0')),
      findsOneWidget,
    );

    // Album 0's read times out after album 1 is on screen.
    await tester.pump(const Duration(seconds: 4));
    await ui.settle();
    expect(find.text('读取失败'), findsNothing);
    expect(ui.albumSongRow(0), findsOneWidget, reason: 'Album 1 stays');
    expect(
      find.descendant(of: ui.albumSongRow(0), matching: find.text('Track 0')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a pick that lands after leaving the album does not close a reopened library',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 8;
      await ui.openLibrary();
      await ui.press('A');
      await ui.settle();
      expect(ui.albumSongRow(0), findsOneWidget);

      final held = Completer<Object?>();
      ui.holdCommand = held;
      await ui.press('A'); // play, reply waits
      await ui.settle();
      final pick = ui.lastCommand;
      expect(pick['action'], 'playLibrary');

      await ui.press('Y'); // close
      await ui.press('Y'); // reopen
      await ui.settle();
      expect(ui.library, findsOneWidget);
      expect(ui.grid, findsOneWidget);

      held.complete({'ok': true, 'requestId': pick['requestId']});
      ui.holdCommand = null;
      await ui.settle();
      expect(ui.library, findsOneWidget, reason: 'The late pick stays out');
      expect(ui.grid, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an empty album list ↑ returns to the albums button', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    ui.albums = 8;
    ui.albumTrackCount = 0;
    await ui.openLibrary();
    await ui.press('A');
    await ui.settle();
    expect(find.text('曲库为空'), findsOneWidget);

    await ui.press('up');
    expect(ui.tabSelected(1), isTrue, reason: '↑ reaches the albums button');
    expect(ui.library, findsOneWidget, reason: 'The empty list stays open');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Y on the output button opens the library and lands in the grid',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 4;
      await ui.load();
      // The chip opens the panel; B closes it onto the chip with no album page
      // underneath.
      await tester.tap(ui.chip);
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-output-panel')), findsOneWidget);
      await ui.press('B');
      await ui.settle();
      expect(ui.chipSelected(), isTrue);
      expect(ui.library, findsNothing);

      await ui.press('Y');
      await ui.settle();
      expect(ui.library, findsOneWidget);
      expect(ui.grid, findsOneWidget);
      expect(ui.cellSelected(0), isTrue, reason: 'Y lands inside the grid');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B in the cover grid closes onto the queue with the selection kept',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 8;
      await ui.load();
      await ui.press('down');
      await ui.press('down');
      expect(ui.rowSelected(2), isTrue);

      await ui.press('Y');
      await ui.settle();
      await ui.press('right');
      expect(ui.cellSelected(1), isTrue);

      await ui.press('B');
      await ui.settle();
      expect(ui.library, findsNothing);
      expect(
        ui.rowSelected(2),
        isTrue,
        reason: 'The queue selection did not move',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'A on the albums button enters the grid without moving the cursor',
    (tester) async {
      final ui = await _Deck.open(tester);
      ui.albums = 8;
      await ui.openLibrary();
      await ui.press('right', repeat: 1);
      expect(ui.cellSelected(2), isTrue);
      await ui.press('up');
      expect(ui.tabSelected(1), isTrue);

      await ui.press('A');
      expect(ui.grid, findsOneWidget);
      expect(
        ui.cellSelected(2),
        isTrue,
        reason: 'A enters the grid on the same cell',
      );

      // In an album's list the same key keeps the album level and its cursor.
      await ui.press('A');
      await ui.settle();
      await ui.press('down');
      expect(ui.albumSongSelected(1), isTrue);
      await ui.press('up');
      await ui.press('up');
      expect(ui.tabSelected(1), isTrue);
      await ui.press('A');
      expect(
        ui.albumSongRow(0),
        findsOneWidget,
        reason: 'The album level is kept',
      );
      expect(ui.albumSongSelected(0), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
