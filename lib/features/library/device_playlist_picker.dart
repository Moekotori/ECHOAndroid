import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../design/cover_art.dart';
import '../../design/sheet_frame.dart';
import 'playlist_picker.dart';

/// The native query returns one extra row so the final page needs no extra trip.
Future<PlaylistDestination?> pickLocalPlaylist(
  BuildContext context, {
  required List<String> trackIds,
  String? header,
  String? exclude,
  bool allowCreate = true,
  bool allowRepeats = false,
  Future<PlaylistTarget> Function()? liked,
}) {
  Future<PlaylistTarget>? favorites;
  return showEchoSheet<PlaylistDestination>(
    context,
    builder: (_) => PlaylistPicker.paged(
      pending: trackIds.length,
      local: true,
      header: header,
      allowCreate: allowCreate,
      page: (query, offset) async {
        final result = await const LocalCollections().targets(
          trackIds,
          query: query,
          offset: offset,
          exclude: exclude,
        );
        final first = offset == 0 && liked != null
            ? await (favorites ??= liked())
            : null;
        return (
          rows: [
            if (first != null &&
                first.title.toLowerCase().contains(query.toLowerCase()))
              first,
            for (final row in result.take(50))
              PlaylistTarget(
                id: row.id,
                title: row.title,
                count: row.count,
                revision: row.revision,
                contains: allowRepeats || trackIds.isEmpty
                    ? null
                    : row.contains,
                covers: [CoverArt(row.id.hashCode, localTrackId: row.coverId)],
              ),
          ],
          nextOffset: result.length > 50 ? offset + 50 : null,
        );
      },
    ),
  );
}
