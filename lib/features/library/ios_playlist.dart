import 'package:echo_platform/echo_platform.dart';

import 'device_playlist_order_page.dart';
import 'track.dart';

({List<String> ids, int total}) matchIosPlaylist(
  String text,
  List<Map> catalog,
) {
  String key(String value) => value.trim().toLowerCase();
  String basename(String path) => path.replaceAll('\\', '/').split('/').last;
  final names = <String, List<String>>{};
  final titles = <String, List<String>>{};
  for (final row in catalog) {
    if (row['available'] == false) continue;
    final id = row['id'] as String;
    final title = key(row['title'] as String);
    final artist = key(row['artist'] as String? ?? '');
    for (final name in {
      row['fileName'],
      row['originalName'],
    }.whereType<String>().map((file) => key(basename(file))).toSet()) {
      if (name.isNotEmpty) (names[name] ??= []).add(id);
    }
    (titles[title] ??= []).add(id);
    if (artist.isNotEmpty) (titles['$artist - $title'] ??= []).add(id);
  }
  String? hint;
  var total = 0;
  final ids = <String>[];
  for (final raw
      in text.replaceFirst('\uFEFF', '').split(RegExp(r'\r\n?|\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      final comma = line.indexOf(',');
      hint = comma >= 0 ? key(line.substring(comma + 1)) : null;
    } else if (!line.startsWith('#')) {
      total++;
      if (total > 10000) {
        throw const FormatException('Playlist exceeds 10000 entries');
      }
      final decoded =
          Uri.tryParse(line)?.pathSegments.lastOrNull ?? basename(line);
      // In a relative M3U path, # and ? can be part of the actual filename.
      final matches =
          names[key(basename(line))] ?? names[key(basename(decoded))];
      final byTitle = titles[hint];
      if (matches?.length == 1) {
        ids.add(matches!.single);
      } else if (byTitle?.length == 1) {
        ids.add(byTitle!.single);
      }
      hint = null;
    }
  }
  return (ids: ids, total: total);
}

final class IosPlaylistOrder implements PlaylistOrderSource {
  IosPlaylistOrder(this.service, this.id, List<Track> tracks)
    : _tracks = [...tracks],
      _keys = [for (var i = 0; i < tracks.length; i++) '$i'];
  final IosAudioFiles service;
  final String id;
  final List<Track> _tracks;
  final List<String> _keys;

  @override
  Future<List<PlaylistOrderItem>> load() async => [
    for (final (i, track) in _tracks.indexed)
      (id: _keys[i], title: track.title, artist: track.artist),
  ];

  @override
  Future<bool> move(String itemId, String anchorId) async {
    final from = _keys.indexOf(itemId), to = _keys.indexOf(anchorId);
    if (from < 0 || to < 0 || from == to) return false;
    final previous = _tracks.map((track) => track.id).toList();
    final updated = [...previous];
    updated.insert(to, updated.removeAt(from));
    final saved = await service.replacePlaylist(
      id: id,
      trackIds: updated,
      expectedIds: previous,
    );
    if (saved == null) return false;
    _tracks.insert(to, _tracks.removeAt(from));
    _keys.insert(to, _keys.removeAt(from));
    return true;
  }

  @override
  void close(int saved) {}
}
