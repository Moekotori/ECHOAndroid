typedef _Json = Map<String, dynamic>;

/// Verify the snapshot before applying the other side of a two-way sync.
bool confirmedCollectionState(
  Map<String, dynamic> before,
  Map<String, dynamic> saved,
  Map<String, dynamic> desired,
  Map<String, dynamic>? report,
) {
  if (saved['key'] != before['key']) return false;
  if (report == null) return saved['revision'] == before['revision'];
  final written = report['revision'] as String?;
  if (written != null && written.isNotEmpty) {
    return written == saved['revision'];
  }
  // Legacy PC: accept an unchanged retained state, or verify every ordered entry.
  if (report['keptExisting'] == true &&
      saved['revision'] == before['revision']) {
    return true;
  }
  if (saved['exists'] != desired['exists']) return false;
  if (saved['exists'] == false) return true;
  if (saved['name'] != desired['name']) return false;
  final actual = (saved['tracks'] as List).cast<_Json>();
  final planned = (desired['tracks'] as List).cast<_Json>();
  if (actual.length != planned.length) return false;
  for (var i = 0; i < actual.length; i++) {
    for (final field in ['title', 'artist', 'album']) {
      String normalized(_Json item) =>
          (item[field] as String? ?? '').trim().toLowerCase();
      if (normalized(actual[i]) != normalized(planned[i])) return false;
    }
    if (((actual[i]['durationMs'] as int) - (planned[i]['durationMs'] as int))
            .abs() >
        2000) {
      return false;
    }
  }
  return true;
}
