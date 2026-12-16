import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/pc_playlist_order.dart';
import 'package:echo_mobile/features/library/ios_playlist.dart';
import 'package:flutter_test/flutter_test.dart';

class _Catalog extends Fake implements LinkCatalog {
  final writes = <(String, String?, String?, String?, bool?)>[];

  @override
  Future<LinkCatalogPage> browse({
    LinkCatalogKind kind = LinkCatalogKind.songs,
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
