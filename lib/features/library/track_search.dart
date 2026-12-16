import 'track.dart';

final _space = RegExp(r'\s+');

List<String> searchTerms(String text) {
  final normalized = text.trim().toLowerCase();
  return normalized.isEmpty
      ? const []
      : normalized.split(_space).toSet().toList();
}

/// Track instances are immutable. Replacement metadata gets its own search key.
class TrackSearchIndex {
  final _keys = Expando<String>();

  bool matches(Track track, List<String> terms) {
    if (terms.isEmpty) return true;
    final key = _keys[track] ??= _keyOf(track);
    return terms.every(key.contains);
  }

  /// Builds keys ahead of the first query, e.g. in idle chunks.
  void prepare(Iterable<Track> tracks) {
    for (final track in tracks) {
      _keys[track] ??= _keyOf(track);
    }
  }

  static String _keyOf(Track track) => [
    track.title,
    track.artist,
    track.album,
    track.folder,
    track.quality.codec,
  ].join('\n').toLowerCase();
}
