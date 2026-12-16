import 'package:echo_platform/echo_platform.dart';

import '../../design/cover_art.dart';
import '../library/device_playlist_actions.dart';
import 'tag_draft.dart';
import 'tag_write_plan.dart';

Future<TagValues?> readDeviceTags(LocalMusicLibrary library, String id) async {
  final tags = await library.readTrackTags(id);
  if (tags == null || !tags.canEdit) return null;
  String gain(String key) {
    final raw = tags.extraTags[key]?.firstOrNull;
    if (raw == null && tags.opusTags) {
      final opusKey = key == LocalTrackTags.replayGainTrackKey
          ? LocalTrackTags.opusTrackGainKey
          : LocalTrackTags.opusAlbumGainKey;
      final value = int.tryParse(tags.extraTags[opusKey]?.firstOrNull ?? '');
      return value == null ? '' : (value / 256 + 5).toStringAsFixed(2);
    }
    if (raw == null) return '';
    final parsed = parseTagReplayGain(raw);
    return parsed != null && parsed.isFinite ? parsed.toString() : raw;
  }

  return TagValues(
    {
      TagField.title: tags.title,
      TagField.artist: tags.artist,
      TagField.album: tags.album ?? '',
      TagField.albumArtist: tags.albumArtist ?? '',
      TagField.genre: tags.genre ?? '',
      TagField.composer: tags.composer ?? '',
      TagField.trackNumber: tags.trackNumber?.toString() ?? '',
      TagField.discNumber: tags.discNumber?.toString() ?? '',
      TagField.year: tags.year?.toString() ?? '',
      TagField.trackGain: gain(LocalTrackTags.replayGainTrackKey),
      TagField.albumGain: gain(LocalTrackTags.replayGainAlbumKey),
      TagField.lyrics: tags.lyrics ?? '',
    },
    hasEmbeddedArtwork: tags.hasEmbeddedArtwork,
    extraTags: tags.extraTags,
    extraTagOrigins: tags.extraTagOrigins,
    opusTags: tags.opusTags,
  );
}

Future<void> saveDeviceTags(
  LocalMusicLibrary library,
  String id,
  TagDraft draft,
) async {
  String? text(TagField field) =>
      draft.changed(field) ? draft[field].trim() : null;
  int? number(TagField field) =>
      draft.changed(field) ? int.tryParse(draft[field].trim()) ?? 0 : null;
  Map<String, List<String>> gain(TagField field) {
    final value = draft[field].trim();
    return replayGainEdits(
      album: field == TagField.albumGain,
      db: value.isEmpty ? null : parseTagReplayGain(value),
      opus: draft.original.opusTags,
    );
  }

  final gainEdits = <String, List<String>>{
    ...draft.extraEdits,
    for (final field in [TagField.trackGain, TagField.albumGain])
      if (draft.changed(field)) ...gain(field),
  };
  await library.saveTrackTags(
    id,
    title: text(TagField.title),
    artist: text(TagField.artist),
    album: text(TagField.album),
    albumArtist: text(TagField.albumArtist),
    genre: text(TagField.genre),
    composer: text(TagField.composer),
    trackNumber: number(TagField.trackNumber),
    discNumber: number(TagField.discNumber),
    year: number(TagField.year),
    lyrics: draft.changed(TagField.lyrics) ? draft[TagField.lyrics] : null,
    artworkBytes: draft.coverBytes,
    removeArtwork: draft.removeArtwork,
    extraTags: gainEdits.isEmpty ? null : gainEdits,
  );
  if (draft.coverChanged) CoverImage.invalidateLocal(id);
  localCollectionChanges.value++;
}
