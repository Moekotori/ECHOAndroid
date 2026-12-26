import 'package:echo_link/echo_link.dart';

import '../library/device_playlist_order_page.dart';

final class PcPlaylistOrder implements PlaylistOrderSource {
  PcPlaylistOrder(this.catalog, this.playlistId, {this.onSaved});
  final LinkCatalog catalog;
  final String playlistId;
  final void Function()? onSaved;
  List<PlaylistOrderItem> _rows = [];

  @override
  Future<List<PlaylistOrderItem>> load() async {
    final rows = <PlaylistOrderItem>[];
    final seen = <String>{};
    for (var page = 1; ; page++) {
      final result = await catalog.browse(
        parentKind: LinkCatalogParent.playlist,
        parentId: playlistId,
        sort: 'playlistOrder',
        page: page,
      );
      for (final row in result.entries) {
        final id = row.playlistItemId;
        if (id == null || !seen.add(id)) {
          throw const FormatException('Playlist changed');
        }
        rows.add((id: id, title: row.title, artist: row.subtitle));
      }
      if (!result.hasNext || result.entries.isEmpty) break;
    }
    _rows = rows;
    return List.of(rows);
  }

  @override
  Future<bool> move(String itemId, String anchorId) async {
    final from = _rows.indexWhere((row) => row.id == itemId);
    final to = _rows.indexWhere((row) => row.id == anchorId);
    if (from < 0 || to < 0 || from == to) return false;
    await catalog.editPlaylist(
      'move',
      id: playlistId,
      itemId: itemId,
      anchorId: anchorId,
      before: from > to,
    );
    _rows.insert(to, _rows.removeAt(from));
    return true;
  }

  @override
  void close(int saved) {
    if (saved > 0) onSaved?.call();
  }
}
