import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/pc_playlist_picker.dart';
import 'package:echo_mobile/features/connect/pc_playlist_order.dart';
import 'package:echo_mobile/features/library/ios_playlist.dart';
import 'package:flutter_test/flutter_test.dart';

class _Catalog extends Fake implements LinkCatalog {
  final writes = <(String, String?, String?, String?, bool?)>[];

  @override
  Future<LinkCatalogPage> browse({
    LinkCatalogKind kind = LinkCatalogKind.songs,
    String bandCategory = '',
    bool directory = false,
    String? filters,
    bool albumArtists = false,
    String? detailLocale,
    String query = '',
    String? sort,
    int page = 1,
    LinkCatalogParent? parentKind,
    String? parentId,
    Future<void>? abort,
  }) async {
    expect(sort, 'playlistOrder');
    expect(parentId, '4');
    return LinkCatalogPage.fromJson({
      'total': 3,
      'page': page,
      'pageSize': 2,
      'entries': <Map<String, dynamic>>[
        if (page == 1) ...[
          {
            'id': '7',
            'kind': 'track',
            'title': 'A',
            'playlistItemId': 'entry:4:12',
          },
          {
            'id': '8',
            'kind': 'track',
            'title': 'B',
            'playlistItemId': 'entry:4:14',
          },
        ] else
          {
            'id': '7',
            'kind': 'track',
            'title': 'A',
            'playlistItemId': 'entry:4:15',
          },
      ],
    });
  }

  @override
  Future<String?> editPlaylist(
    String action, {
    String? id,
    String? name,
    List<String>? trackIds,
    String? itemId,
    String? anchorId,
    bool? before,
  }) async {
    writes.add((action, id, itemId, anchorId, before));
    return null;
  }
}

void main() {
  test(
    'PC batch confirmation stops on error and retries only remaining tracks',
    () async {
      final ids = List.generate(252, (i) => 'track-$i');
      final batches = <List<String>>[];
      final saved = await addPcPlaylistBatches(
        '4',
        ids,
        active: () => true,
        submit: (batch) async {
          batches.add(batch);
          if (batches.length == 2) throw const LinkException('Disconnected');
        },
      );
      expect(saved, ids.take(100).toSet());
      expect(batches.map((b) => b.length), [100, 100]);
      final retried = await addPcPlaylistBatches(
        '4',
        ids.where((id) => !saved.contains(id)),
        active: () => true,
        submit: (batch) async {
          batches.add(batch);
        },
      );
      expect(batches.last.length, 52);
      expect([...saved, ...retried], ids);
    },
  );

  test(
    'PC batch body accounts for UTF8, escaping, and changes of connected device',
    () async {
      final ids = List.generate(130, (i) => '${'曲目"'.padRight(208, '曲')}$i');
      var active = true;
      var requests = 0;
      final confirmed = await addPcPlaylistBatches(
        '4',
        ids,
        active: () => active,
        submit: (batch) async {
          requests++;
          expect(
            utf8
                .encode(
                  jsonEncode({'action': 'add', 'id': '4', 'trackIds': batch}),
                )
                .length,
            lessThanOrEqualTo(16384),
          );
          if (requests == 2) active = false;
        },
      );
      expect(requests, 2);
      expect(confirmed, isNotEmpty);
      expect(confirmed.length, lessThan(100));
      expect(confirmed.toList(), ids.take(confirmed.length));
    },
  );

  test(
    'PC playlist order moves a repeated entry using its own ID across pages',
    () async {
      final catalog = _Catalog();
      final order = PcPlaylistOrder(catalog, '4');
      final rows = await order.load();
      expect(rows.map((row) => row.title), ['A', 'B', 'A']);
      await order.move(rows[2].id, rows[0].id);
      await order.move(rows[2].id, rows[1].id);
      expect(catalog.writes, [
        ('move', '4', 'entry:4:15', 'entry:4:12', true),
        ('move', '4', 'entry:4:15', 'entry:4:14', false),
      ]);
    },
  );

  test(
    'M3U matches repeated items over 256 KiB through the 10,000 entry boundary',
    () {
      const catalog = [
        {'id': 'a', 'title': 'A', 'fileName': 'a.mp3'},
        {'id': 'b', 'title': 'B', 'fileName': 'b.mp3'},
      ];
      final source = List.generate(
        10000,
        (i) => '/${'folder/'.padLeft(135, 'x')}${i.isEven ? 'a' : 'b'}.mp3',
      );
      final text = source.join('\n');
      expect(
        utf8.encode(source.take(2001).join('\n')).length,
        greaterThan(256 * 1024),
      );
      final result = matchIosPlaylist(text, catalog);
      expect(result.total, 10000);
      expect(result.ids, List.generate(10000, (i) => i.isEven ? 'a' : 'b'));
      expect(
        () => matchIosPlaylist('$text\na.mp3', catalog),
        throwsFormatException,
      );
    },
  );

  test('iOS M3U matches filenames or metadata and retains repeated rows', () {
    final result = matchIosPlaylist(
      '''#EXTM3U
folder/First%20Track.flac
#EXTINF:2,Artist - Second
old-path.flac
folder/First%20Track.flac
#EXTINF:2,Artist - Ambiguous
unavailable.flac
''',
      [
        {'id': 'a', 'title': 'First', 'fileName': 'First Track.flac'},
        {'id': 'b', 'title': 'Second', 'artist': 'Artist'},
        {'id': 'c', 'title': 'Ambiguous', 'artist': 'Artist'},
        {'id': 'd', 'title': 'Ambiguous', 'artist': 'Artist'},
      ],
    );
    expect(result.ids, ['a', 'b', 'a']);
    expect(result.total, 4);
  });
}
