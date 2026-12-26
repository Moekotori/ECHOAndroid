import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../library/playlist_track_picker.dart';
import '../library/track.dart';
import 'pc_stream_track.dart';

/// Stop at the first unconfirmed command. The picker keeps the remaining IDs
/// in order and requires an explicit retry.
Future<Set<String>> addPcPlaylistBatches(
  String playlistId,
  Iterable<String> ids, {
  required bool Function() active,
  required Future<void> Function(List<String>) submit,
}) async {
  const limit = 16 * 1024;
  final overhead = utf8
      .encode(jsonEncode({'action': 'add', 'id': playlistId, 'trackIds': []}))
      .length;
  final confirmed = <String>{};
  var batch = <String>[];
  var size = overhead;
  Future<bool> flush() async {
    if (batch.isEmpty) return true;
    if (!active()) return false;
    try {
      await submit(batch);
      if (!active()) return false;
      confirmed.addAll(batch);
      batch = [];
      size = overhead;
      return true;
    } on Exception {
      return false;
    }
  }

  for (final id in ids.toSet()) {
    final bytes = utf8.encode(jsonEncode(id)).length;
    if (batch.length == 100 || size + bytes + (batch.isEmpty ? 0 : 1) > limit) {
      if (!await flush()) return confirmed;
    }
    if (bytes + overhead > limit) return confirmed;
    size += bytes + (batch.isEmpty ? 0 : 1);
    batch.add(id);
  }
  await flush();
  return confirmed;
}

Future<void> pickPcPlaylistTracks(
  BuildContext context,
  CompanionSession session,
  String playlistId,
  String title,
  bool Function() active,
) async {
  final stop = Completer<void>();
  final catalog = session.catalog;
  bool current() => !stop.isCompleted && active();
  try {
    await Navigator.push<List<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaylistTrackPicker.from(
          title: title,
          load: (query, offset, _) async {
            if (!current()) throw const LinkException('Session changed');
            final page = await catalog.browse(
              query: query,
              page: offset + 1,
              abort: stop.future,
            );
            if (!current() || page.page != offset + 1) {
              throw const LinkException('Session changed');
            }
            return (
              tracks: [
                for (final row in page.entries)
                  if (row.kind == 'track' || row.kind == 'song')
                    Track(
                      id: row.id,
                      title: row.title,
                      artist: row.metadata['artist'] as String? ?? row.subtitle,
                      album: row.metadata['album'] as String? ?? '',
                      duration: Duration(
                        milliseconds:
                            (row.metadata['durationMs'] as num?)?.round() ?? 0,
                      ),
                      quality: AudioQuality.lossy(
                        row.metadata['codec'] as String? ?? '',
                        '',
                        mqa: row.mqa,
                      ),
                      cover: pcTrackCover(session, row),
                      indexKey: row.id,
                    ),
              ],
              present: <String>{},
              nextOffset: page.hasNext && page.entries.isNotEmpty
                  ? offset + 1
                  : null,
            );
          },
          onAdd: (tracks) => addPcPlaylistBatches(
            playlistId,
            tracks.map((t) => t.id),
            active: current,
            submit: (ids) async {
              await catalog.editPlaylist('add', id: playlistId, trackIds: ids);
            },
          ),
        ),
      ),
    );
  } finally {
    stop.complete();
  }
}
